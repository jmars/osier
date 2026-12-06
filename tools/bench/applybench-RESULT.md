# applybench — MLTON U0's RESULT (the apply seat's GO/NO-GO)

Unit: U0 of `handoff-mlton-apply-plan` (§3) — the instrument plus the baseline
that decides whether U1 (D1, the frame-free saturated hop) is dispatched.

## The two numbers

| what | value | how |
| --- | --- | --- |
| dispatch overhead per saturation entry | **31.7 ns/entry** (named defun head), **36.8 ns/entry** (capturing-lambda head) | `tools/bench/applybench.sh`, 9 alternating pinned runs per arm, medians; generic arm 38.99 ns/entry vs direct-call control 7.25 ns/entry over 1e8 entries |
| the apply family's share of the fib job's wall | **0.85 %** of a census-instrumented run (~**1.1 %** with the 26 % census tax removed), **0.74 %** by the bench × the measured entry rate | one profiled `NativeMain.main --ssa Fib.fib` self-compile: `QBE_PROF=1` native, 165.4 s, 165,271 samples, `dropped=0` |

## The verdict

> U1 dispatches only if family share >= 2% of wall OR ns/entry >= 30.

**GO. The share leg FAILS (0.85 % < 2 %) and the ns/entry leg PASSES
(31.7 >= 30), so U1 is dispatched on the per-entry leg — by 6 %, which is
thin. Read the caveat below before pricing U1's win.**

## Why the share is 1 % and not the plan's 2–6 %: THE ENTRY MASS COLLAPSED

The plan's §1c arithmetic used w650's census (424.7 M apply entries / 644 s =
659 k entries/s). Today's tree does **38,486,538 entries in 165.4 s =
232,700 entries/s** — 2.8x fewer entries per second and 11x fewer entries per
job, because the `Check.*` fix (ledger #1398) cut the compile's fixed term
~14x. Consequence for U1: the plan's projection "50 ns -> 2.4 %" is
"50 ns -> 0.85 %" on today's tree; at the measured 31.7 ns/entry the D1 hop's
whole win is ~0.6–0.8 % of the job wall. That clears the house bar (0.5 %) but
not by much, and U1's four-run A/B has to resolve it.

The hot-site ranking moved with it (this run's table vs w650's):

| site | today | w650 |
| --- | --- | --- |
| `Prelude.foldl` (var 2, nontail) | 11,546,165 = 30.0 % | 104.9 M = 24.7 % |
| `Prelude.listMapGo` (var 1) | 7,717,878 = 20.1 % | 4.6 M = 1.1 % |
| `Prelude.foldr` (var 2, tail) | 3,669,834 = 9.5 % | 3.5 M = 0.9 % |
| `Prelude.listFilterGo` (var 1) | 1,378,248 = 3.6 % | 154.2 M = 36.3 % |
| `Prelude.concatMap` | not in the top 20 | 151.5 M = 35.7 % |

The mass is still 99.9 % var-head (multiton) and still the unspecialised
originals, so the plan's N1 (no per-site singleton analysis) stands.

## The one profiled run (measured)

```
# emit (4 min): the compiler knob-ON, from the repo root
QBE_APPLY_CENSUS=1 RUN_STACK_KB=131072 node osier-compiler/run.js --batch emit.json
# build (55 s): vendor/qbe/qbe E.ssa > E.s; cc -O2 -c tools/qbe/prof.c -o .prof.o;
#               cc E.s .prof.o -o elmc -lc -lm
# run (165 s, loadavg 4.6 before / 15.8 after on a 32-cpu host):
AOTRUN_ARGV=1 QBE_HEAP_MB=32768 QBE_ALLOC_CENSUS=1 QBE_PROF_OUT=fib.prof \
  ./elmc NativeMain.main --ssa Fib.fib tiny.manifest     # fib.elm only, per w650's recipe
tools/qbe/prof-report.sh elmc fib.prof 2000
```

Family rows (self samples, of 165,271 CPU samples — 0.85 % together):
`Rt.apply` 280 (0.17 %), `Rt.applyGo` 522 (0.32 %), `Rt.applyPartGo` 1,
`Rt.applyTailGo` 111 (0.07 %), `Rt.apply-tail` 22, `rt_call2r` 145 (0.09 %),
`Rt.rootPush` 148, `Rt.rootPop` 130, `Rt.rootPushValueArray` 39. Adjacent
rows, not the generic path: `Rt.applyStatic` (U5a's static partial) 2163
(1.31 %), `malloc` 194 / `free` 209 (shared with every allocation),
`Rt.copyWords` 8.

**The 26 % census tax, stated because it deflates every other share**:
`censSeat` 7.61 % + `Rt.=` 7.61 % + `Rt.allocKind` 7.61 % + `censBump` 3.03 %
+ `censTick` 0.45 %. Dividing it out moves the family from 0.846 % to ~1.15 %;
the bench's independent estimate from the measured entry rate is 0.74 %. The
two instruments agree at ~1 %, and they agree per-entry too: the family rows
sum to ~30 ns/entry at 232.7 k entries/s, against the bench's 31.7.

The census join is exact in the same stderr: per-site sum 38,486,538 =
`apply entries=` 33,660,815 + `apply-tail entries=` 4,825,723, 0 ids outside
the static note, 827 declared / 571 fired.

## The instrument's own checks (what makes the 31.7 a number)

* `applybench.sh` refuses unless the generic arm's emit carries
  `q_Rt_x2eapply` and the direct arm's carries none (measured: 1 and 0).
* Every arm must print the hand-checked constant 5,000,150,000,000
  (= passes(1000) × [n(n+1)/2 + n], n = 100000); a wrong answer exits 4.
* A-vs-A control (mode 3 = mode 0's code, a separate process): **0.02 %**
  between their medians on the final run, mode spreads 2.8 % / 1.9 %; the
  direct arm's 0.72 s runs spread 17 %, which is this bench's noise floor —
  the delta is stable anyway (31.74 by medians, 31.81 by minima).
* Two earlier sessions are recorded in the report as contended and are NOT
  used: one at loadavg 7→30 gave an A-vs-A of 10.7 % (the driver's own
  invalidation rule), one 3-run at loadavg 6–8 gave 32.6 with 3.5–6 % spreads.

## What this does NOT say

* Nothing about how much of the 31.7 ns D1 actually removes — that is the
  plan's 73 %-of-251-instructions PROJECTION, unmeasured until U1 lands.
* Nothing about the w32 arm (measured at w64 only).
* The share is from ONE run on a loaded host; it is CPU-time based (prof.c
  samples ITIMER_PROF), so the shares are load-tolerant, the wall is not.
* The fib job here took 165 s, not the plan's ~13 min: the plan's cost model
  for this run is stale by the same Check.* ratio as its entry count.
