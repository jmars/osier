#!/usr/bin/env bash
# qbe-bootstrap.sh — THE BOOTSTRAP: a LOCAL .ssa seed + qbe + cc, no node, no elm.
#
#   tools/qbe-bootstrap.sh [--out <path>] [--verify] [--emit-check] [--check] [--status] [--freeze]
#
# THE SEED IS A RELEASE-TIME ARTIFACT, NOT A CURRENCY (2026-11-24).  The
# committed seed was doing four jobs at once and only ONE of them needs it in
# git:
#   (a) a change detector — the CORPUS BASELINE
#       (tools/osier-corpus-baseline.ssa.sha256) does this better and cheaper.
#       It stays committed: a move forces an accounted re-freeze, which now
#       folds into the unit's own commit (protocol note, no code change here).
#   (b) the bootstrap property — replaced by `--verify`, which is now
#       SELF-CONTAINED: emit₁ (the node lane) -> build elmc from emit₁ ->
#       emit₂ (elmc compiling the same sources) -> byte-compare.  NO SEED.
#   (c) the always-on invariant "the selfhost emit SUCCEEDS and the ABI marker
#       is sane" — `--verify`'s first two lines, reported BEFORE the compare,
#       so a red there is distinguishable from a fixpoint red;
#   (d) a known-good compiler for a fresh checkout / the artifact — THIS is the
#       release-time job: a human commits the seed deliberately at the paper
#       freeze (RELEASE-TIME below).
# So tools/bootstrap/compiler.ssa and its .abi are NOT tracked any more: a
# fresh checkout has NO seed, `--freeze` writes one LOCALLY, and only the
# release step puts it in git.
#
# WHAT THIS IS FOR.  Since P8 (osier-delete-zinc) the only way to get a
# compiler out of a bare checkout was: build compiler.js with elm 0.19.2, then
# run the whole compiler through node (run.js) to emit QBE IL, then qbe+cc —
# i.e. node and elm were the root of the compiler's own build.  They are not
# any more for the QBE lane: the whole compiler's .ssa is a FIXED POINT
# (qbe-selfhost.sh's oracle: the compiler the .ssa builds re-emits the same
# .ssa byte-for-byte), so that one file plus the vendored backend and a C
# compiler rebuild the compiler — no node, no elm, no interpreter.
#
# THE CHAIN (default mode, and the only mode that is node-free):
#   1. ABI GUARD   the seed's marker vs the CURRENT tree (abi-fingerprint.sh).
#                  A .ssa and a runtime object from different revisions link
#                  cleanly and then read each other's structs at the wrong
#                  offsets — a silent wrong answer.  Refuses on a mismatch.
#   2. rt.o        (ZIGHOST Z6: DELETED — no runtime object; the runtime is Mid
#                  and is emitted into the .ssa, so this step is gone.)
#   3. qbe         vendor/qbe/qbe (built by tools/qbe-build.sh: cc + make only).
#   4. cc          seed.ssa -> .s -> the native compiler, linked with libc.
#
# --verify READS NO SEED.  It is the emit₁/elmc/emit₂ chain of qbe-selfhost.sh
# minus that script's second determinism emit and its wall-clock budget —
# those belong to the whole-corpus ORACLE, and a bootstrap check must not
# depend on the thing it bootstraps away:
#   1. emit₁   RUN_STACK_KB=131072 node osier-compiler/run.js --batch <manifest>
#              (exactly the emit --freeze freezes, into scratch)
#   2. abi     the ABI marker DERIVED from this tree + the layout census; if a
#              LOCAL seed marker exists it must agree.  REPORTED, never gated.
#   3. elmc    vendor/qbe/qbe emit₁.ssa -> .s -> cc -> the native compiler
#   4. emit₂   AOTRUN_ARGV=1 QBE_HEAP_MB=<heap> elmc NativeMain.main --ssa …
#   5. cmp     emit₂ == emit₁, byte for byte — THE FIXED POINT.
# stdout is exactly three lines, and the exit is 0 iff the first and the third
# are green (0 = the fixed point holds — the semantic other gates depend on):
#   emit: OK <bytes> | emit: FAIL <the compiler's words>
#   abi: sane <detail> | abi: DRIFTED <detail>
#   fixpoint: EXACT <bytes> | fixpoint: DIFFERS <n1 vs n2 B> <first divergence>
# Every step and timing goes to stderr, so the three lines stay machine-
# readable.  A DIFFERS is a FINDING (the native driver's emit and the node
# lane's disagree): report the shape, do NOT re-freeze over it and do not
# weaken the check.
#
# WHY THE SEED IS STILL PLAIN TEXT.  tools/bootstrap/compiler.ssa is ~64 MB of
# plain QBE IL (63,884,936 B at the 816078f checkpoint).  Compressing it would
# cost the whole property: the chain above would need a decompressor, i.e. a
# tool that is not qbe and not cc.  The seed's entire value is that two
# binaries the tree already vendors rebuild the compiler from it.
#
# THE SEED IS A SEED, NOT A CURRENCY.  It WILL drift as sources change, and
# that is fine: a stale seed still bootstraps, and the compiler it builds
# compiles the CURRENT sources.  `--status` (and tools/osier-numbers.sh's
# `seed status:` line) reports FRESH/STALE and NEVER fails — and the STALE
# verdict comes from the EXACT CHECK (emit the manifest and cmp against the
# LOCAL seed, the work --freeze does minus the write), not from hashing the
# manifest inputs: a source-hash proxy cannot see an emit that fails or
# produces different bytes.  The load-bearing correctness oracle is still the
# .ssa fixed point and the test suites — not this file's age.  Do not add a
# gate on staleness.
#
# REGENERATION (the only path here that touches node besides --status; see
# PROVENANCE.md):
#   tools/qbe-bootstrap.sh --freeze
# re-emits the seed from the CURRENT manifest with the stock compiler and
# re-freezes the marker with it.  Both must move together.  It writes a LOCAL
# file and is a no-op in git.
#
# RELEASE-TIME (the paper/artifact freeze — ledger #328-era decision, the
# owner's words: "why are we keeping frozen baselines and seeds for a compiler
# which is actively in flux?").  A human, deliberately, ONCE:
#   tools/qbe-bootstrap.sh --freeze      # regenerate the seed and its marker
#   tools/qbe-bootstrap.sh --verify      # all three lines green FIRST
#   git add -f tools/bootstrap/compiler.ssa tools/bootstrap/compiler.ssa.abi
#   git commit -m "release: commit the bootstrap seed (release-time artifact)"
# The -f is required because both paths are in .gitignore.  The release must
# carry a seed whose --verify is EXACT: a committed seed that is not a fixed
# point of its own tree ships a wrong answer.
#
# Usage / env:
#   --out <path>              where the native compiler lands
#                             (default $ROOT/out/bin/qbe-bootstrap; out/ is
#                             is gitignored).  Also QBE_BOOTSTRAP_BIN.
#   QBE_BOOTSTRAP_WORK        scratch dir instead of a fresh mktemp -d.
#   QBE_BOOTSTRAP_HEAP_MB     GC heap for --verify's native emit (default
#                             32768, the value qbe-selfhost.sh uses: 16384 was
#                             recorded as panicking once the manifest grew the
#                             middle tier).  The corpus's live set is multi-GB:
#                             too small a heap is a LOUD panic, not a wrong
#                             answer.
#   QBE_BOOTSTRAP_VERIFY=1    same as --verify.
#   QBE_PROF=1                link tools/qbe/prof.c into the elmc that runs
#                             emit₂ (dev-only, the default link untouched; see
#                             the cc line in step 3). QBE_PROF_OUT/QBE_PROF_HZ
#                             are the shim's own knobs; resolve the dump with
#                             tools/qbe/prof-report.sh.
#
# Exit: 0 the requested mode's contract holds (--verify: the fixed point);
#       1 the ABI guard fired (seed vs tree mismatch — the message names the
#       component); 2 tooling failure (a missing prerequisite, qbe/cc failed);
#       3 --verify's EMIT half failed (emit₁ or emit₂: the tree's own sources do
#       not compile, or the compiler built from emit₁ cannot emit);
#       4 --verify's byte identity DIFFERS (a FINDING about the two lanes).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

SEED="$ROOT/tools/bootstrap/compiler.ssa"
ABI="$ROOT/tools/bootstrap/compiler.ssa.abi"
MANIFEST="$ROOT/osier-compiler/selfhost/manifest.json"
ENTRY="NativeMain.main"
BIN="${QBE_BOOTSTRAP_BIN:-$ROOT/out/bin/qbe-bootstrap}"
# The native emit's GC heap, in MB.  --verify runs the SAME emit₂ qbe-selfhost
# does, so it takes that script's default: 32768.  16384 is the value every
# pre-mid-tier whole-compiler run used and it was recorded panicking once the
# manifest grew the middle tier.  It is a knob because a smaller machine can
# lower it and pay with time (or a loud `heap exhausted` panic).
HEAP_MB="${QBE_BOOTSTRAP_HEAP_MB:-32768}"
VERIFY=0
if [ "${QBE_BOOTSTRAP_VERIFY:-0}" = 1 ]; then VERIFY=1; fi

MODE=bootstrap
while [ $# -gt 0 ]; do
  case "$1" in
    --out)    BIN="$2"; shift 2;;
    --verify) VERIFY=1; shift;;
    --check)  MODE=check; shift;;
    --freeze) MODE=freeze; shift;;
    --status) MODE=status; shift;;
    --emit-check) MODE=emit-check; shift;;
    *) echo "qbe-bootstrap: unknown argument '$1'" >&2; exit 2;;
  esac
done
if [ "$MODE" = bootstrap ] && [ "$VERIFY" = 1 ]; then MODE=verify; fi

say()   { printf '%s\n' "$*"; }
step()  { printf '%s\n' "$*" >&2; }
die()   { printf 'qbe-bootstrap: %s\n' "$*" >&2; exit 2; }
now()   { date +%s%N; }
secs()  { awk -v a="$1" -v b="$2" 'BEGIN { printf "%.1f", (b - a) / 1000000000 }'; }

# ---- --freeze: regenerate the seed AND its marker, together ---------------
# The ONLY node-using path in this file.  It runs the stock compiler (node
# run.js --batch) over the CURRENT selfhost manifest, because the seed must be
# the stock emit's own bytes; a seed from anywhere else would not be the fixed
# point.
if [ "$MODE" = freeze ]; then
  command -v node >/dev/null 2>&1 || die "node not found (--freeze needs the stock compiler)"
  command -v jq   >/dev/null 2>&1 || die "jq not found (--freeze builds the batch manifest)"
  [ -f "$MANIFEST" ] || die "manifest missing: $MANIFEST"
  mkdir -p "$(dirname "$SEED")"
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/qbe-freeze.XXXXXX")"
  trap 'rm -rf "$WORK"' EXIT
  # FOOTGUN (plan.md §6): a failed emit used to write its `err ...` payload
  # straight ONTO the committed seed and truncate it (hit three times).  Emit
  # to a temp path and rename only on success, so a failed freeze can never
  # touch the seed.
  jq --arg out "$WORK/emit.ssa" --arg entry "$ENTRY" \
     '.groups[0].output = $out | .groups[0].entry = $entry' "$MANIFEST" > "$WORK/emit.json"
  t0=$(now)
  # RUN_STACK_KB: the stock emit compiles the compiler's own sources, whose
  # Mid.RtPrims trees are deep nested Ifs — Mid.Audit's walker (and the
  # lowering behind it) recurses past node's default V8 stack.  run.js's own
  # re-exec knob (its header documents exactly this class).
  RUN_STACK_KB="${RUN_STACK_KB:-131072}" node "$ROOT/osier-compiler/run.js" --batch "$WORK/emit.json" || die "the stock emit failed"
  t1=$(now)
  case "$(head -c 4 "$WORK/emit.ssa")" in
    "err "*) die "the stock emit FAILED: $(head -c 300 "$WORK/emit.ssa")";;
  esac
  [ -s "$WORK/emit.ssa" ] || die "the stock emit produced no output"
  mv "$WORK/emit.ssa" "$SEED"
  "$ROOT/tools/qbe/abi-fingerprint.sh" --write "$ABI" "$SEED" >&2
  say "qbe-bootstrap: seed frozen — $(stat -c %s "$SEED") bytes in $(secs "$t0" "$t1") s, marker in $ABI"
  exit 0
fi

# ---- --emit-check: THE SUBSET CHECK (the emit₁ half of --verify, nothing else)
# The Osier subset refuses library calls real elm accepts (`>>`, `String.split`,
# …) and a src/ file that uses one is un-emittable by the self-host front end —
# a class NO gate can see: the fixture gate, TestMain and the corpus were all
# green when H2 landed `String.split` in Elm/Parser/Expression.elm; only the
# selfhost emit refused it (ledger #396).  Since the seed is untracked, nothing
# else runs that emit at landing time — so: run this in the WORKER's tree before
# commit for any unit that touches osier-compiler/src/, and at landing.
# ~2 min quiet / ~3.5 min loaded.  Writes nothing; reads no seed.
#   stdout: one line — `emit: OK <bytes> B in <secs> s` | `emit: FAIL <the compiler's words>`
#   exit:   0 OK · 3 the emit failed (a subset violation or a broken tree) · 2 tooling
if [ "$MODE" = emit-check ]; then
  command -v node >/dev/null 2>&1 || die "--emit-check is the node lane; node not found"
  command -v jq   >/dev/null 2>&1 || die "jq not found (--emit-check builds the batch manifest)"
  [ -f "$MANIFEST" ] || die "manifest missing: $MANIFEST"
  [ -f "$ROOT/osier-compiler/compiler.js" ] || die "osier-compiler/compiler.js missing (rebuild through the seam)"
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/qbe-emit-check.XXXXXX")"
  trap 'rm -rf "$WORK"' EXIT
  jq --arg out "$WORK/emit.ssa" --arg entry "$ENTRY" \
     '.groups[0].output = $out | .groups[0].entry = $entry' "$MANIFEST" > "$WORK/emit.json"
  t0=$(now)
  RUN_STACK_KB="${RUN_STACK_KB:-131072}" node "$ROOT/osier-compiler/run.js" --batch "$WORK/emit.json" || true
  t1=$(now)
  case "$(head -c 4 "$WORK/emit.ssa" 2>/dev/null)" in
    "err "*) say "emit: FAIL $(head -c 300 "$WORK/emit.ssa")"; exit 3;;
    *)      [ -s "$WORK/emit.ssa" ] || { say "emit: FAIL (no output)"; exit 3; }
            say "emit: OK $(stat -c %s "$WORK/emit.ssa") B in $(secs "$t0" "$t1") s"; exit 0;;
  esac
fi

# ---- --verify: THE SELF-CONTAINED FIXED POINT (reads NO seed) --------------
# See the header.  stdout is exactly three lines; every step and timing goes to
# stderr so the three lines stay machine-readable.
if [ "$MODE" = verify ]; then
  command -v node >/dev/null 2>&1 || die "--verify's emit₁ is the node lane; node not found"
  command -v jq   >/dev/null 2>&1 || die "jq not found (--verify builds the batch manifests)"
  command -v cc   >/dev/null 2>&1 || die "cc not found"
  [ -f "$MANIFEST" ] || die "manifest missing: $MANIFEST"
  [ -f "$ROOT/osier-compiler/compiler.js" ] \
    || die "osier-compiler/compiler.js missing — emit₁ is the STOCK compiler; build it once: osier-compiler/build.sh"

  QBE="$ROOT/vendor/qbe/qbe"
  if [ ! -x "$QBE" ]; then
    step "== 0/4 $QBE missing — building it (tools/qbe-build.sh: cc + make only)"
    "$ROOT/tools/qbe-build.sh" >&2 || die "qbe build failed"
  fi

  CLEAN=1
  if [ -n "${QBE_BOOTSTRAP_WORK:-}" ]; then
    WORK="$QBE_BOOTSTRAP_WORK"; CLEAN=0; mkdir -p "$WORK"
  else
    WORK="$(mktemp -d "${TMPDIR:-/tmp}/qbe-verify.XXXXXX")" || die "mktemp -d failed"
  fi
  if [ "$CLEAN" = 1 ]; then trap 'rm -rf "$WORK"' EXIT; else trap ':' EXIT; fi
  E1="$WORK/emit1.ssa"; E2="$WORK/emit2.ssa"; ELC="$WORK/elmc"

  # ---- 1. emit₁: the node lane's own emit (exactly what --freeze freezes) --
  step "== 1/4 emit₁: RUN_STACK_KB=${RUN_STACK_KB:-131072} node osier-compiler/run.js --batch <manifest>"
  t0=$(now)
  jq --arg out "$E1" --arg entry "$ENTRY" \
     '.groups[0].output = $out | .groups[0].entry = $entry' "$MANIFEST" > "$WORK/emit.json"
  e1_rc=0
  RUN_STACK_KB="${RUN_STACK_KB:-131072}" \
    node "$ROOT/osier-compiler/run.js" --batch "$WORK/emit.json" >"$WORK/emit1.log" 2>&1 || e1_rc=$?
  t1=$(now)
  # run.js exits 0 on a compile error — the payload lands in the OUTPUT FILE,
  # so the size and the `err ` prefix are both checked (the aebaf92 class).
  e1_bad=""
  if [ "$e1_rc" != 0 ]; then
    e1_bad="node exited $e1_rc: $(tail -c 300 "$WORK/emit1.log" | tr '\n' ' ' | sed 's/  */ /g; s/^ //; s/ $//')"
  elif [ ! -s "$E1" ]; then
    e1_bad="the emit wrote no output"
  elif [ "$(head -c 4 "$E1")" = "err " ]; then
    e1_bad="$(head -c 300 "$E1" | tr '\n' ' ' | sed 's/  */ /g; s/^ //; s/ $//')"
  fi

  # ---- 2. abi: the tree's own ABI view (REPORTED, never gated) ------------
  # The marker is DERIVED from this tree, so the honest questions are "does the
  # derivation itself hold" (the census parses to its expected name set; the
  # fingerprint computes) and "does a LOCAL seed's marker agree with it" when
  # one exists.  No committed marker is needed — that is the point.
  abi_state=sane
  if ! census_out="$("$ROOT/tools/qbe/layout-census.sh" --check 2>&1)"; then
    abi_state=DRIFTED
    abi_detail="layout-census --check FAILED: $(printf '%s' "$census_out" | tr '\n' ' ' | cut -c1-200)"
  elif ! fp_out="$("$ROOT/tools/qbe/abi-fingerprint.sh" 2>&1)"; then
    abi_state=DRIFTED
    abi_detail="the marker could not be derived: $(printf '%s' "$fp_out" | tr '\n' ' ' | cut -c1-200)"
  else
    marker="$(printf '%s\n' "$fp_out" | sed -n 's/^abi-marker=//p' | head -1)"
    if [ ! -f "$ABI" ]; then
      abi_detail="marker $marker from this tree; no local seed marker to compare (release-time artifact)"
    else
      local_marker="$(grep -E '^abi-marker=' "$ABI" | head -1 | cut -d= -f2-)"
      if [ "$local_marker" != "$marker" ]; then
        abi_state=DRIFTED
        abi_detail="the LOCAL seed marker is $local_marker, this tree computes $marker — re-freeze: tools/qbe-bootstrap.sh --freeze"
      else
        abi_detail="marker $marker; the local seed marker agrees"
      fi
    fi
  fi

  if [ -n "$e1_bad" ]; then
    printf 'emit: FAIL %s\n' "$e1_bad"
    printf 'abi: %s — %s\n' "$abi_state" "$abi_detail"
    printf 'fixpoint: NOT RUN — emit₁ failed, so there is no compiler to reach a fixed point with\n'
    [ "$CLEAN" = 1 ] || step "qbe-bootstrap: scratch kept at $WORK"
    exit 3
  fi
  printf 'emit: OK %s B\n' "$(stat -c %s "$E1")"
  printf 'abi: %s — %s\n' "$abi_state" "$abi_detail"
  step "== 2/4 emit₁ OK in $(secs "$t0" "$t1") s"

  # ---- 3. build elmc FROM emit₁ (no seed, no node beyond emit₁) -----------
  step "== 3/4 vendor/qbe/qbe emit₁.ssa -> elmc.s; cc -> $ELC"
  t2=$(now)
  "$QBE" "$E1" > "$WORK/elmc.s" || die "qbe exited non-zero on emit₁"
  [ -s "$WORK/elmc.s" ] || die "qbe produced no output"
  # (VAL-REMOVAL V1/U1c-2a D11) the same rule as tools/qbe/qbe-mk.sh: a
  # QBE_WORDWIDTH=32 link is non-PIE so static data stays below 2^28.
  PIE_FLAG=()
  if [ "${QBE_WORDWIDTH:-64}" = "32" ]; then
    PIE_FLAG=(-no-pie)
  fi
  # DEV-ONLY PROFILER (opt-in; the DEFAULT link is untouched) — the same hook
  # tools/qbe/qbe-mk.sh carries at its own cc line.  QBE_PROF=1 links
  # tools/qbe/prof.c (setitimer(ITIMER_PROF), PCs to a ring, dumped at exit)
  # into the elmc that runs emit₂, so ONE --verify attributes the native hour
  # instead of leaving its R/F/W split a projection.  Set QBE_PROF_OUT=<path>
  # to catch the dump (the shim writes it at exit; it defaults to stderr) and
  # QBE_PROF_HZ to size the ring — 4 194 304 samples at 1000 Hz covers 70 min
  # of CPU, and emit₂'s ~92 min DROPS ITS OLDEST SAMPLES there (the dump's
  # `dropped=` says so).  Resolve with tools/qbe/prof-report.sh.
  PROF_O=()
  if [ "${QBE_PROF:-0}" = 1 ]; then
    PROF_O=("$WORK/prof.o")
    cc -O2 -c "$ROOT/tools/qbe/prof.c" -o "${PROF_O[0]}" \
      || die "QBE_PROF=1 but the profiler shim failed to build"
  fi
  cc "$WORK/elmc.s" "${PROF_O[@]}" "${PIE_FLAG[@]}" -o "$ELC" -lc -lm || die "cc failed"
  [ -x "$ELC" ] || die "cc produced no executable"
  t3=$(now)
  step "== 3/4 elmc $(stat -c %s "$ELC") B in $(secs "$t2" "$t3") s"

  # ---- 4. emit₂: elmc compiling the SAME sources -------------------------
  jq -r --arg out "$E2" '.groups[] | (.sources[] | .), "-> \($out)"' \
    "$MANIFEST" > "$WORK/run.manifest"
  step "== 4/4 AOTRUN_ARGV=1 QBE_HEAP_MB=$HEAP_MB $ELC $ENTRY --ssa $ENTRY <manifest>"
  t4=$(now)
  e2_rc=0
  AOTRUN_ARGV=1 QBE_HEAP_MB="$HEAP_MB" "$ELC" "$ENTRY" --ssa "$ENTRY" "$WORK/run.manifest" \
    >"$WORK/emit2.log" 2>&1 || e2_rc=$?
  t5=$(now)
  e2_bad=""
  if [ "$e2_rc" != 0 ]; then
    e2_bad="the native compiler exited $e2_rc: $(tail -c 300 "$WORK/emit2.log" | tr '\n' ' ' | sed 's/  */ /g; s/^ //; s/ $//')"
  elif [ ! -s "$E2" ]; then
    e2_bad="the native compiler wrote no .ssa"
  elif [ "$(head -c 4 "$E2")" = "err " ]; then
    e2_bad="$(head -c 300 "$E2" | tr '\n' ' ' | sed 's/  */ /g; s/^ //; s/ $//')"
  fi
  step "== 4/4 emit₂ $(secs "$t4" "$t5") s"
  if [ -n "$e2_bad" ]; then
    printf 'fixpoint: NOT RUN — emit₂ failed (%s)\n' "$e2_bad"
    [ "$CLEAN" = 1 ] || step "qbe-bootstrap: scratch kept at $WORK"
    exit 3
  fi

  # ---- 5. THE FIXED POINT ------------------------------------------------
  if cmp -s "$E2" "$E1"; then
    printf 'fixpoint: EXACT %s B — the compiler built from emit₁ re-emits emit₁ byte-for-byte\n' \
      "$(stat -c %s "$E1")"
    [ "$CLEAN" = 1 ] || step "qbe-bootstrap: scratch kept at $WORK"
    exit 0
  fi
  d_first="$(cmp "$E1" "$E2" 2>&1 | head -1 || true)"
  d_byte="$(printf '%s' "$d_first" | sed -n 's/.*differ: byte \([0-9]*\).*/\1/p')"
  d_line="$(printf '%s' "$d_first" | sed -n 's/.*line \([0-9]*\).*/\1/p')"
  printf 'fixpoint: DIFFERS %s B (emit₁) vs %s B (emit₂), first divergence at byte %s (line %s)\n' \
    "$(stat -c %s "$E1")" "$(stat -c %s "$E2")" "${d_byte:-?}" "${d_line:-?}"
  # The FINDING's shape, on stderr: the first divergent region from each side.
  # Reporting it is the whole deliverable — do NOT re-freeze over it.
  from=$(( ${d_line:-1} > 20 ? ${d_line:-1} - 20 : 1 ))
  to=$(( from + 39 ))
  step "   first divergent region: lines $from-$to, emit₁ (node lane) then emit₂ (elmc)"
  step "   --- emit₁"
  sed -n "${from},${to}p" "$E1" | sed 's/^/   | /' >&2
  step "   --- emit₂"
  sed -n "${from},${to}p" "$E2" | sed 's/^/   | /' >&2
  [ "$CLEAN" = 1 ] || step "qbe-bootstrap: scratch kept at $WORK"
  exit 4
fi

# ---- the seed + its marker must both be present ---------------------------
# A fresh checkout has neither: the seed is a RELEASE-TIME artifact (header),
# so the message names the local regeneration rather than a committed file.
[ -s "$SEED" ] || die "no local seed at $SEED (a fresh checkout has none — the seed is a release-time artifact; regenerate locally: tools/qbe-bootstrap.sh --freeze)"

# ---- REPORT-ONLY STATUS (never a gate, never refuses) ---------------------
# The seed status answers TWO questions.
#   (1) ABI: does the seed's view of the runtime interface match this tree's
#       the runtime interface — abi-fingerprint.sh --status (cheap, no node).
#   (2) EXACT: would the stock emit of the current manifest reproduce the
#       LOCAL seed byte-for-byte?  This is the work --freeze does minus
#       the write (~7-8 s), and it is the ONLY check that can say "the seed
#       does not correspond to these sources".  The old status hashed the
#       manifest INPUTS (a proxy) and could report FRESH while the emit had
#       been IMPOSSIBLE since stage 4 — a missing manifest source made --freeze
#       die with "unknown name: gcProgram" — because hashing inputs cannot see
#       an emit that fails or produces different bytes.  A status line that
#       cannot detect the failure it names is the class plan.md §6 has fought
#       four times.  This stays REPORT-ONLY (a stale seed still bootstraps;
#       the load-bearing oracle is the .ssa fixed point), but it now tells the
#       truth.
if [ "$MODE" = status ]; then
  command -v node >/dev/null 2>&1 || die "node not found (--status runs the exact emit)"
  command -v jq   >/dev/null 2>&1 || die "jq not found (--status builds the batch manifest)"
  [ -f "$MANIFEST" ] || die "manifest missing: $MANIFEST"
  printf 'seed %s bytes, %s\n' "$(stat -c %s "$SEED")" "$(sha256sum "$SEED" | cut -c1-16)…"
  printf 'abi-marker %s\n' "$(grep -E '^abi-marker=' "$ABI" | cut -d= -f2)"
  printf 'abi  %s\n' "$("$ROOT/tools/qbe/abi-fingerprint.sh" --status "$ABI")"
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/qbe-status.XXXXXX")"
  trap 'rm -rf "$WORK"' EXIT
  jq --arg out "$WORK/emit.ssa" --arg entry "$ENTRY" \
     '.groups[0].output = $out | .groups[0].entry = $entry' "$MANIFEST" > "$WORK/emit.json"
  if ! RUN_STACK_KB="${RUN_STACK_KB:-131072}" node "$ROOT/osier-compiler/run.js" --batch "$WORK/emit.json" 2>"$WORK/node.err"; then
    printf 'exact STALE — the selfhost emit FAILED (tooling): %s\n' \
      "$(tail -c 200 "$WORK/node.err" | tr '\n' ' ' | sed 's/  */ /g; s/^ //; s/ $//')"
    exit 0
  fi
  case "$(head -c 4 "$WORK/emit.ssa")" in
    "err "*) printf 'exact STALE — the selfhost emit FAILED: %s\n' "$(head -c 300 "$WORK/emit.ssa")"; exit 0;;
  esac
  [ -s "$WORK/emit.ssa" ] || { printf 'exact STALE — the selfhost emit produced no output\n'; exit 0; }
  if cmp -s "$WORK/emit.ssa" "$SEED"; then
    printf 'exact FRESH — the selfhost emit reproduces the LOCAL seed byte-for-byte\n'
  else
    printf 'exact STALE — the selfhost emit differs from the LOCAL seed (%s vs %s bytes); re-freeze: tools/qbe-bootstrap.sh --freeze\n' \
      "$(stat -c %s "$WORK/emit.ssa")" "$(stat -c %s "$SEED")"
  fi
  exit 0
fi

# ---- 1. THE ABI GUARD -----------------------------------------------------
# Fails LOUDLY and SPECIFICALLY: abi-fingerprint.sh names which component of
# the runtime interface moved.  A guard that cannot be shown to fire is not
# delivered — tools/qbe/abi-fingerprint.sh --check against a perturbed copy is
# the demonstration (see $ROOT/tools/bootstrap/PROVENANCE.md).
guard_rc=0
"$ROOT/tools/qbe/abi-fingerprint.sh" --check "$ABI" || guard_rc=$?
if [ "$guard_rc" = 3 ]; then
  printf 'qbe-bootstrap: REFUSING — the seed does not match this tree (above).\n' >&2
  printf '   Regenerate the seed and the marker TOGETHER: tools/qbe-bootstrap.sh --freeze\n' >&2
  exit 1
elif [ "$guard_rc" != 0 ]; then
  die "the ABI guard could not run (exit $guard_rc)"
fi

# ---- preflight (before anything expensive, and before any output) ---------
command -v cc >/dev/null 2>&1 || die "cc not found"

# ---- 2. the vendored backend ----------------------------------------------
# (ZIGHOST Z6 deleted step "1/4 rt.o": there is no runtime object any more.  The
# runtime is Mid and is emitted into the .ssa, so the seed links against libc
# and nothing else — see the link step below and qbe-mk.sh's tombstone.)
QBE="$ROOT/vendor/qbe/qbe"
if [ ! -x "$QBE" ]; then
  step "== 1/3 $QBE missing — building it (tools/qbe-build.sh: cc + make only)"
  "$ROOT/tools/qbe-build.sh" >&2 || die "qbe build failed"
fi

if [ "$MODE" = check ]; then
  say "qbe-bootstrap: CHECK OK — seed $(stat -c %s "$SEED") B, ABI marker matches, qbe present"
  exit 0
fi

# ---- scratch ---------------------------------------------------------------
CLEAN=1
if [ -n "${QBE_BOOTSTRAP_WORK:-}" ]; then
  WORK="$QBE_BOOTSTRAP_WORK"; CLEAN=0; mkdir -p "$WORK"
else
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/qbe-bootstrap.XXXXXX")" || die "mktemp -d failed"
fi
if [ "$CLEAN" = 1 ]; then trap 'rm -rf "$WORK"' EXIT; else trap ':' EXIT; fi
mkdir -p "$(dirname "$BIN")"

# ============================ 4. .ssa -> .s ============================
step "== 2/3 $QBE $SEED -> compiler.s"
t1=$(now)
"$QBE" "$SEED" > "$WORK/compiler.s" || die "qbe exited non-zero"
[ -s "$WORK/compiler.s" ] || die "qbe produced no output"
t2=$(now)

# ============================ 5. .s -> native compiler ============================
step "== 3/3 cc compiler.s -> $BIN"
t3=$(now)
# ZIGHOST Z6: no runtime object.  The seed defines everything it calls — the
# Mid runtime is IN the .ssa and the `rt_callN` dispatch table with it — so the
# link is compiler.s + libc.  B4 had already deleted the Zig `main`, which is
# why no objcopy strip was needed before; now there is no object to strip.
# (VAL-REMOVAL V1/U1c-2a D11) the same rule as tools/qbe/qbe-mk.sh: a
# QBE_WORDWIDTH=32 link is non-PIE so static data stays below 2^28.
PIE_FLAG=()
if [ "${QBE_WORDWIDTH:-64}" = "32" ]; then
  PIE_FLAG=(-no-pie)
fi
cc "$WORK/compiler.s" "${PIE_FLAG[@]}" -o "$BIN" -lc -lm || die "cc failed"
[ -x "$BIN" ] || die "cc produced no executable"
t4=$(now)

# ---- the arity table, explicitly -------------------------------------------
# `$rt_call0..$rt_callN` are DEFINED by the seed (Il/Lower.emitRTCall...).  Until
# Z6 the other half of that ABI term lived in hostshim.zig as `extern fn rt_callN`
# declarations; with the Zig side deleted the table has ONE owner, so the check
# is now "the seed declares and the binary defines the same count" — it catches a
# truncated table (a runtime `arity exceeds the qbe rt_callN table` death) on the
# side that still exists.
# The trailing `\(` anchors the pattern: without it `rt_call2r` (the two-range
# bridge, NOT an arity entry) matches as `rt_call2` and the count is off by one
# — MEASURED on the first run of this check.
# U3a: the arity entries' RESULT CLASS is the closure ABI's, and it moved from
# `:ret` to `:val` with the apply-chain conversion — so the pattern is
# class-agnostic.  The claim here is the COUNT ("the seed declares and the
# binary defines the same number of rt_callN symbols"), which the class does
# not touch; pinning the old spelling made this check die on the first seed
# regenerated after the flip.
# FM-1 (d9f73bb): the bridges' class moved again, `:val` -> `l` on the word arm
# (a Value is one word there), so the class is now matched by `:?` + any class
# token — pinning `(ret|val)` made this check die on the first post-FM-1 seed
# (MEASURED: "the seed exports 0, the linked compiler defines 17").
expect_n="$(grep -cE '^export function :?[a-z]+ \$rt_call[0-9]+\(' "$SEED" || true)"
if command -v nm >/dev/null 2>&1; then
  have_n="$(nm "$BIN" 2>/dev/null | grep -cE ' T rt_call[0-9]+$' || true)"
  say "qbe-bootstrap: rt_callN table — the seed exports $expect_n, the linked compiler defines $have_n"
  [ "$expect_n" = "$have_n" ] \
    || die "the linked compiler defines $have_n of the $expect_n rt_callN symbols the seed exports"
else
  say "qbe-bootstrap: nm not found — the rt_callN table cross-check was NOT run" >&2
fi

say "qbe-bootstrap: qbe      $(secs "$t1" "$t2") s  ($(stat -c %s "$WORK/compiler.s") B .s)"
say "qbe-bootstrap: cc       $(secs "$t3" "$t4") s  ($(stat -c %s "$BIN") B native compiler)"
say "qbe-bootstrap: OK — $BIN built from the local seed; node and elm not invoked"
[ "$CLEAN" = 1 ] || say "qbe-bootstrap: scratch kept at $WORK"
exit 0
