# The byte-cursor mechanism reproducer (midcval, ledger #315)

`run-cursor-repro.sh` builds one real emit twice — unpatched, and with **three
instructions** inserted into one native-frame defun — and runs both. The
question it answers is not "is the compiler wrong today" (it is not: the
unpatched emit is clean) but **"is the hazard the validator's R2 row names
actually a GC fault, or only a shape a checker dislikes"**.

The R2 row that started this is ledger #315: `%s37` in
`q_Mid_x2eRtLayout_x2ebigLiteralFitsFixnum` holds
`%t141 =l add %t132, 1` where `%t132 =l loadl %s37` is a heap **byte
pointer** — an interior address with arbitrary low bits — stored into a slot
the `live` bump covers.

## The mechanism

The word arm's scan is `Rt.gcScavValue` (`osier-compiler/runtime.mid:6983-7003`),
one call per cell of `[f+24, f+24+8*live)` in every frame on the chain
(`runtime.mid:7300-7325`):

    word v = wload(c, 0);
    word tag = v & 7;
    if (tag == 1) { wstore(c, 0, payload(call Rt.gcScavPtr(mknum(v - 1)), 0) + 1); }
    if (tag == 7) { call Rt.gcVD(...); }          # POISON: a loud die

A **byte cursor** is such a word: an address inside an object's body, so its low
three bits are whatever the byte offset says. With tag `...001` the collector
**follows** it: `Rt.gcScavPtr` (`runtime.mid:6859-6900`) masks the tag off and
reads `flags = wload(ptr, -2)` / `count = wload(ptr, -1)` **relative to a body
address it is not actually at**, i.e. it reads the object's own header words and
payload words as a header:

* `flags` lands on the real `count` word, so `cls` comes out 0 → `phys` 0;
* `count` lands on the object's first **payload** word — a tagged Value — so
  `Rt.gcPromoteAlloc` is asked for a block of that many words;
* the heap grows to its ceiling and dies at `runtime.mid:6833-6834`
  (`young promote out of memory`), or — on a heap that could satisfy it —
  copies a nonsense block.

With tag `...111` the same word is the POISON and `Rt.gcVD` dies immediately.
Either way it is a collector fault on a word the emitter's own contract
(`docs/mid-c.md` §3 contract 1: a scanned slot holds a VAL or the constant 0)
says cannot be there.

## The patch

`tools/qbe/fixtures/midgc-reclaim.elm` is the carrier: it allocates ~192 MB
against a 16 MB heap, so the collector runs 30 times per run (MEASURED, the
`midgc: c=` lines), and its `build` defun is a native frame whose `@else_1`
already holds a genuine young cons cell across a collecting call. Three
instructions go in after `storel %t11, %s3`, where `storel 5, %lp` already
covers slots 0..4:

    	%curs0 =l and %t11, -8      # payload base of the cons cell
    	%curs1 =l add %curs0, 9     # +8 into the body, +1 tag -> an interior cursor
    	storel %curs1, %s0          # into a slot `live = 5` covers

`%t11` is `build`'s recursive result — a genuine young cons cell, tag `...001` —
so `and %t11, -8` is its payload base and `+9` is one byte into its first
payload cell with the tag bits saying "follow me". `%s0` is written by the
defun's own `storel %t12, %s0` **after** the next collecting call and read only
at `@ret`, so **the patch changes no value the program computes**: the only
thing that can observe it is the scan.

A second control uses the SAME three instructions with the tag cleared
(`add %curs0, 8`, tag `...000`, which the scan skips). If that one died too, the
cause would be the added instructions and not the tag — the script says so out
loud.

## The commands

    tools/midcval/repro/run-cursor-repro.sh            # emit, build, run all three
    OSIER_ROOT=/workspace WORK=/tmp/x tools/midcval/repro/run-cursor-repro.sh

The emit runs the MAIN checkout's `compiler.js` (it is gitignored; a fresh
worktree has none) and the link is the gate's own line — vendored `qbe`, then
`cc <out>.s -o <out> -lc -lm`, which is exactly `tools/qbe/qbe-mk.sh`'s
(`ZIGHOST Z6` deleted the runtime object; the runtime is emitted into the .ssa).
Nothing is committed: `$WORK` (default `/tmp/midcval-cursor-repro`) holds the
`.ssa`, the `.s`, the binaries and both runs' stdout/stderr, and is regenerated
on every run.

Exit: `0` both clean, `1` patched died with the control clean, `2` harness
error (missing tool, the emit failed, the patch did not apply, the control was
not clean).

## The outcome, MEASURED 2026-11-25 (this tree, `main` @ 065d34b + items A/B)

    == run (QBE_HEAP_MB=16, QBE_MIDGC_STATS=1)
      control  unpatched (CONTROL)        exit=0  stdout=0  collects=30
      tag0     same 3 instrs, tag 0       exit=0  stdout=0  collects=30
      cursor   same 3 instrs, tag 1       exit=1  stdout=  collects=0
               die: qbe-rt: midgc: young promote out of memory: heap at its ceiling of 128qbe-rt: midgc: young promote out of memory

**THE HAZARD IS REAL.** The unpatched binary prints `0` and exits 0 after 30
collects. The patched binary prints NOTHING and exits 1 on the FIRST collection
that reaches the cursor — before any `midgc: c=` line, which is why the collect
count is 0 on that run. The die text is the runtime's own; its first clause is
`Rt.gcNumOut` writing `… heap at its ceiling of 128` (the MB suffix is lost in
that path) and `Rt.die` writing the second message on the same line without a
newline — quoted verbatim above rather than tidied.

The tag-0 twin is the control that makes the cause the TAG and not the added
instructions: identical three instructions, exit 0, 30 collects, stdout `0`.

The validator agrees about the premise, independently of the runtime
(informational rows the script prints when a validator binary is built):

    base:   0 R2 row(s) in $q_MidgcReclaim_x2ebuild
    cursor: 5 R2 row(s) in $q_MidgcReclaim_x2ebuild   (slot %s0, mask 3, live = 5)
    tag0:   0 R2 row(s) in $q_MidgcReclaim_x2ebuild

i.e. the cursor sits in a slot the `live` bump covers at a collecting call, and
R2 sees exactly that — which is the premise the runtime run then exercises. (R2
is flow-insensitive per slot, so it reports the slot at every safepoint in the
defun, not only at the one where the store has happened; the store at
`@else_1 [11]` precedes the call at `[12]`, which is one of the five.)

## What this does NOT show

* **Not an emitter defect.** The committed emit is clean: the patch is
  synthetic. What is proven is that the SHAPE the validator reports is a
  collector fault, so the R2 rows are worth triaging rather than dismissing.
* **Not that the C1 midgc flake is this.** Ledger #315 calls that a HYPOTHESIS;
  this run makes the mechanism real and leaves the attribution to whoever has a
  failing C1 reproduction.
* **Not a tag-7 (POISON) reproducer.** The `+7` variant (`tag 7`) is not
  exercised here; `tools/midcval/fixtures/tag7.ssa` pins the validator side of
  that arm, and the runtime die is `Rt.gcVD`'s.
* **Not measured at a heap the fault could be masked at.** `HEAP_MB` is a knob
  (`HEAP_MB=8` was also run by hand during this unit: same die, ceiling 64).
  A heap large enough to satisfy the bogus promote request would turn the die
  into a copy of nonsense — untested.

## If it ever reports BOTH CLEAN

Then the hazard did not manifest on that tree, and the honest move is to find
out **why** rather than to tune the patch: (a) no collection inside the window
(check the `collects=` column and the `midgc: scavenge` lines), (b) the slot not
scanned (read the `storel N, %lp` bump before the call and the scan window
`[f+24, f+24+8*live)`), or (c) a range check in `Rt.gcScavPtr` saving it (a
cursor that lands outside `[youngStart, youngCursor)` is returned unchanged —
that is exactly what a cursor derived from a FIXNUM does, MEASURED during this
unit: the first draft of the patch used `n - 1`, a fixnum, and the patched
binary ran clean).
