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

# ITEM D — the real defun, SEED-LESS

`run-biglit-repro.sh` + `BigLitRepro.elm` ask the question the mechanism
reproducer leaves open: **does the REAL `bigLiteralFitsFixnum`, on the REAL
compiler's emit, ever leave its byte cursor in a scanned slot across a
collection** — and if the run is clean, exactly why. No seed is involved: the
compiler's own sources are compiled as a PROGRAM, so the emit contains the real
`q_Mid_x2eRtLayout_x2ebigLiteralFitsFixnum` (no 58-minute `--freeze`).

The defun is `Mid.RtLayout.bigLiteralFitsFixnum : String -> Bool`
(`osier-compiler/src/Mid/RtLayout.elm:1458`, EXPOSED at `:23`): a LEXICAL check
on the digit string — `String.startsWith`, `String.dropLeft`, a recursive
`leadingZeros`, then a length + lexicographic compare. The compare's body is the
byte loop, and the cursor is `%t141 =l add %t132, 1` with `%t132 =l loadl %s6`.

## The fixture

`BigLitRepro.elm` imports `Mid.RtLayout` and calls the defun twice per
iteration, 2000 iterations, consing and consuming one cell per iteration:

* `zerosDigits` — 500 leading zeros and a digit. `leadingZeros` recurses 500
  deep and every `String.dropLeft` allocates, so **the defun owns most of the
  allocation**, and the scavenges land inside it. MEASURED at 16 MB: a
  prototype of this loop with 250 leading zeros collects 38 times; with 500 it
  collects 108 — the extra 70 are the defun's own string walk.
* `boundDigits` — 19 digits, the same length as `wordFixnumLimit`, so the
  length test falls through to the lexicographic byte loop.

The program prints the number of TRUE verdicts, so the correct answer is exactly
`2000` (the zero-padded literal fits; 2^60 + 1 does not) and a miscompile is
visible without a golden file.

## The commands

    tools/midcval/repro/run-biglit-repro.sh          # emit, premise, build, 3 arms, ~7 s
    tools/midcval/repro/run-biglit-repro.sh --path2  # + the selfhost arm (minutes)

The emit is the main checkout's compiler (read-only; `compiler.js` is gitignored
and a fresh worktree has none) over THIS tree's `src/Mid/RtLayout.elm`. Its
PROVENANCE is the compiler.js actually used, which the script now prints as a
sha256 (a commit id does not identify it — the file is a build artefact):

    cd <checkout with compiler.js> && QBE=1 QBE_ENTRY=BigLitRepro.main \
      node run.js <abs>/BigLitRepro.elm <abs>/osier-compiler/src/Mid/RtLayout.elm /tmp/…/biglit.ssa

then `vendor/qbe/qbe biglit.ssa > biglit.s` and `cc biglit.s -o biglit -lc -lm`
(the gate's own line — ZIGHOST Z6 emits the runtime INTO the `.ssa`, so there is
no runtime object to link), then the CONTROL at `QBE_HEAP_MB=64` and the arms at
`16` and `8` with `QBE_MIDGC_STATS=1`.

## The premise, MEASURED

`midcval` on the emit reports **23 R2 rows** naming
`q_Mid_x2eRtLayout_x2ebigLiteralFitsFixnum` (the whole-file totals — dominated
by the runtime, which this program inlines — are R1 1007, R2 1379, R3 130, R5 0,
R6 0 over 318 defuns / 60,646 instructions; the defun's 23 are the number that
matters here). The premise holds — but read what the rows SAY:

    R2 q_Mid_x2eRtLayout_x2ebigLiteralFitsFixnum @allocjoin_18 [10]: scanned slot %s0 may carry
       tag 1 (HEAP pointer) or 7 (POISON) (mask 187, live = 6)
    … 23 rows, ALL on slot %s0, mask 187, live = 3..8 …

THOSE NUMBERS ARE THE PRE-UNIT-4 MEASUREMENT and the counts have moved with the
landed units: unit 4 made R2 per-CALL (the defun 23 → 18 rows, the whole file R2
1379 → 1643) and its fix round added the escape-at-CALL class (the defun 18 → 22,
the whole file 1643 → 2129, +486 rows all at a call that passes a frame-slot
address). The rows' MASKS moved too: MEASURED on this emit the defun's 22 rows
are 14 × `%s2` mask 170, 3 × `%s2` mask 255, 3 × `%s3` mask 255 and 2 × `%s4`
mask 255 — most are the mask-170 arithmetic-built class, not the escape class.
Read the number and the masks the script prints for YOUR tree; the CLASS of row
is what this section is about.

THE CURRENT EMIT, MEASURED 2026-11-25 (unit 5): compiler.js
`506acfed2b25c98e42f0c6096531f412229fa34e14edf09cad818b2c3a39897d`, emit
`be3351730efbf1f94380a5ec106990ba69496ce79faee61b9dd3877bce249fce` (1,977,241 B,
318 defuns / 60,659 instructions) → whole file R1 1007, R2 **2123**, R3 130,
R5 0, R6 0; the defun's **22** rows with the SAME histogram as above (14 × `%s2`
mask 170, 3 × `%s2` mask 255, 3 × `%s3` mask 255, 2 × `%s4` mask 255). The 2129
above and the `04629760…` compiler.js under "The outcome" are an EARLIER run of a
different emit: 6 rows is the emit moving, not a unit.

On this emit the rows name **`%s2`** — the pre-unit-4 rows named `%s0`, the
result slot, because the whole-defun join made every slot's history visible at
every call. Two properties of R2 explain the shape, and both matter for reading
any row:

* the slot fact is **the fact that reaches THIS call** (`lean/Midcval/Flow.lean`,
  a forward dataflow over the CFG), including the escape rule that TOPs a slot
  whose address was passed to the callee — not the defun-wide join unit 3 read
  (`Origin.lean`'s `slots` is still there, for R1b/R3 only). A `loadl` COPIES a
  word, so the copy's fact is recorded at the LOAD and travels with the state
  (`Flow.lean`'s `St.temps`), which is why a `storel` to the source slot between
  the load and the store does not launder it;
* R2 prints **one row per safepoint, the LOWEST unsafe slot in the window**
  (`lean/Midcval/Checks.lean:340`, `firstBit`), so the rows are a LADDER: a row
  naming `%s2` does not mean `%s6` is safe — it means `%s2` is lower. On this
  emit 14 of the 22 rows name `%s2` with mask 170, the arithmetic-built word,
  not the cursor.

## The outcome, MEASURED 2026-11-25 (this tree + the compiler.js sha256
`046297604bd41dc1fa933d329fb9694673cac1cc75dd4f1cbfb60fcacec4a346` the script
printed for the emit)

    == run: control 64 MB, arms 16 MB and 8 MB (QBE_MIDGC_STATS=1)
      control  same binary, 64 MB (CONTROL)   exit=0  stdout=2000  collects=26
      arm16    same binary, 16 MB             exit=0  stdout=2000  collects=108
      arm8     same binary, 8 MB              exit=0  stdout=2000  collects=222

No die line, no POISON, no wrong answer: the REAL defun runs to the correct
result through 108 and 222 collections. **ALL CLEAN is the finding, and the
reason is in the emit, not in the heap pressure.**

## Why it is clean — measured from the `.ssa`, not asserted

The script prints the `live` window and the last store to every slot in it, for
every collecting call in the defun. The cursor is stored at `@strnext_27`
(`storel %t141, %s6`) — a block whose only successor is the loop header, so no
collection can happen while it is there. The first collecting call after the
byte loop is at `@join_24`, and it is preceded by

@join_24
	blit %s3, %s6, 8          # %s6 := a copied Value — the cursor is gone
	blit %s2, %s7, 8
	storel 8, %lp
	%t199 =l call $q_Rt_x2e_x3d(l %s6, %s7, %s7, w 2)

Across all 17 collecting calls in the defun (23 call sites, 6 of them `Rt.die`, which never return), every scanned slot holds one of:
the prologue's `0`; a small tagged constant (`storel 3` / `storel 4` / `storel 8`
— tags 3/4/0, which `Rt.gcScavValue` SKIPS); a `c_strlen` result (a fixnum, tag
0); or a copied **Value** (tag 1 — a genuine heap pointer, which the scan is
supposed to follow and which is rooted precisely because it sits in a scanned
slot). **No slot in any window holds a word whose low bits are 1 or 7 while not
being the object.** That is the whole of the clean run.

## The divergence from the seed, and what it means

Ledger #315's row for this defun names `%s37` with `live = 42..46` — a ~46-slot
frame. This emit gives the defun an **8-slot** frame (`alloc8 88`, `live` 3..8)
and puts the cursor in `%s6`, which dies before the call. INTERPRETATION: slot
assignment moved between the seed's compiler and this tree (the seed is the last
CHECKPOINT, and `Lower.elm` has landed units since), so the window the seed's
row described is not the window this emit has. It also follows that the seed's
row — a flow-insensitive slot fact like this one — was never proof that the
cursor sat in the window at that collection.

So the honest state of ITEM D is: **the premise reproduces (23 R2 rows on the
real defun, no seed); the HAZARD does not reproduce on the current emit**, and
the measured reason is the emit's slot assignment, not the loop's allocation
pressure (108 and 222 collections did not change the answer). Making the loop
allocation-heavier cannot change it: the cursor is dead at every call before the
loop's allocation matters.

## Path 2 — the real selfhost compiler (bonus arm)

`--path2` runs `/workspace/out/bin/qbe-bootstrap` (the native compiler built
from the seed the validator measured) on a generated source with `PATH2_N`
(default 1000) big integer literals, under `QBE_HEAP_MB=16`:

    ( cd <checkout> && AOTRUN_ARGV=1 QBE_HEAP_MB=16 QBE_MIDGC_STATS=1 \
        ./out/bin/qbe-bootstrap NativeMain.main --ssa BigLitSrc.main /tmp/…/p2.manifest )

The compiler reads its corpus from `osier-compiler/` RELATIVE TO ITS CWD, so it
must run from a checkout root; it writes only the manifest's output path
(`/tmp`). It is a multi-minute arm (the corpus is compiled once per process at
~68 s/MB native), which is why it is opt-in.

MEASURED 2026-11-25 on `/workspace/out/bin/qbe-bootstrap` (17,402,776 B,
built 2026-11-24 23:16 from the seed the validator measured):

* **`QBE_HEAP_MB=64`, 8 big literals** — exit 0 in 6m58s, **6,731 collections**,
  `"elmc: wrote 1 outputs"`, a 1,869,598 B emit. **CLEAN**: the real compiler,
  running the real defun on real big-literal sources under a heap 512x smaller
  than its default (32,768 MB), produced its output with no die.
* **`QBE_HEAP_MB=16`, 1000 big literals** — killed at the arm's 1500 s timeout
  after **12,974 collections**, no die line, no wrong output, no emit written.
  **INCONCLUSIVE**, and the reason is cost, not the hazard: the compiler
  compiles its corpus once per process and at 16 MB the collector's share
  (~60 ms per mark, 6,731 of them already at 64 MB) dominates the run. 16 MB is
  below the practical floor for this arm; the completed tiny-heap data point is
  64 MB.

## What this does NOT show

* **Not that the defun is unsafe today.** It is not, on this emit, for the
  measured reason above. The rows that remain are the flow-insensitive slot
  facts, and the `%s0`/`%s2` ladder is what R2's one-row-per-safepoint reporting
  shows first.
* **Not a claim about the seed's window.** The seed's 46-slot emit is not in
  this tree (untracked since `065d34b`), so the seed's row cannot be re-measured
  here; only its text is quoted.
* **Not a heap-size sweep.** 64/16/8 MB only; a heap large enough to satisfy a
  bogus promote would turn a die into a silent nonsense copy, untested.
* **Not an emitter fix.** This unit measures; the fix (rooting the cursor, or
  refusing the shape) is its own unit.
