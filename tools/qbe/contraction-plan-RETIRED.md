# The contraction plan is RETIRED — read this before re-dispatching any "inline-alloc hoist" unit

Written 2026-12-10 by orchestrator5 after w774's re-dispatch measured the premise.
The memory node `handoff-contraction-plan` (and its "priced and never taken" line)
was STALE; the record tools were unreachable post-restart, so the correction lives
here. This file supersedes the node until it is writable again.

## Measured state (w774, on b79b837, selfhost manifest)

- **C1 "site-hoist" — ALREADY SHIPPED**, landed 2026-11-23 as `bfb8677` and it is
  what the tree emits today. It lives at `Mid/Qbe/Lower.elm:10872-10981`
  (`AllocAddrs`/`AllocHoist`/`allocHoistFor`), the two preamble shapes at
  `:10996-11185`, spliced by `withPrologue` `:19796`; per-defun state at
  `:3201`/`:5674`/`:6247`. Defaults: `run.js:230` — `QBE_NOCSE` unset resolves to
  **1**, and `rungOn rung level = level >= rung` (`:10203`), so level 1 = C1 ON.
  `selfhost/NativeMain.elm:1653-1670` is the hand-copied twin.
- **Measured effect of C1**: emit 107,611,202 -> 100,047,952 B (-7,563,250 B,
  -7.03%); `loadl $rt_glob` 43,863 -> 5,135; worst defun (`Mid.Js.Emit.wasmHost`)
  1,174 loads -> 1 (the six loads + the absent check stay per-site by design).
- **int7 cost: a WASH** — A/B/A/B on natives from each emit: 195/201 vs 196/203 s,
  +0.76%, inside spread; all four `.ssa` byte-identical (`md5 dadfce70…`).
  Keep C1 for the emit; it buys no wall.
- **C2 "site-cap" — MEASURED NO-GO** (`Lower.elm:10212-10219`): capping measured
  -19.16 MB of emit for **+24.4% int7**. Rung 2 stays off.
- **C4 "local CSE" (rung 3) is the ONLY projected rung left.** Not taken.

## Stale contract text — FIX BEFORE ANY RUNG WORK

`Mid/QbeModule.elm:163` and `TestMain.elm:26239` spell the RETIRED negation
("0 (unset) = every rung ON … 1 = the pre-C1 bytes"), contradicting `run.js:230`
and `rungOn`. A unit that trusts those comments could "restore" the pre-C1 bytes
believing it was restoring shipping. First unit to touch the rungs fixes both.

## Dispatch status

- C1: DO NOT DISPATCH — shipped.
- C2: DO NOT DISPATCH — NO-GO by measurement.
- C4: OPEN, projected, never taken. The word-arm tag-test inline
  (`symbolNamePtr` accessor; the fix Lower's own comment names; ~31,366 inline
  sym allocs, the top measured allocation seat per w775's census) is the
  first-named follow-up on top of the C1 default — separate unit, Lower.elm.
