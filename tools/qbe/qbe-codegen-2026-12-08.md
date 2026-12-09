# Does QBE leave performance on the table? — the codegen-quality measurement

**The question.** `emit₂` (the native self-compile) runs 5,515 s of CPU. That code is
QBE's output. Is QBE's codegen leaving real performance on the table?

**The answer, up front.** No — not in the sense the question asks. The measured
QBE-attributable cost (its register allocator's spills, its address arithmetic, its
redundant store/reload pairs) is **~3% of the hour, ~163 s of 5,515**. The hour is
spent in the *word-arm calling convention* — a 40-byte cell frame per call, every
intermediate stored to a cell and reloaded, boxed booleans and i61 tag round trips —
and QBE compiles that faithfully. There is nothing to pick up from upstream: `master`
is **one commit** past our pin and that commit is arm64-only.

Measured 2026-12-09 on branch `cnc/wt/w776`, tree `b79b837` (the main tip),
worktree `/workspace/.cnc/wt/w776`, `nproc` 32, load ~4 (four other workers running).

---

## 1. VERSION — what we vendored, and what upstream has since

| | |
| --- | --- |
| pin | `e786f06032fefa2e3790d6b1c9e31ed138f475a6` "rv64: use pc-relative addressing for globals" |
| pin date | cgit says **2026-06-08 12:01 +0200**; `THIRD-PARTY.md` records 2026-06-02 |
| nearest tag | `v1.3` = `c0818978` (2026-05-13) — the pin is well past it |
| local patches | (a) `copy.c` `phicopyref()` class test (2026-10-18); (b) the `tcall` instruction across 14 files (2026-10-23) |
| upstream `master` today | `180d2eb4` "arm64: fix width of stores through V31" (2026-11-09, Esteban Luna) |

**The upstream gap is one commit.** I read `c9x.me/git/qbe.git` over plain HTTP (the
git protocol and cgit's HTTPS endpoint both refuse here) and walked `master`: its log
opens `180d2eb4` then `e786f060`, and `180d2eb4`'s parent is `e786f060`. So **our pin +
1**, and the subject says what it is: an arm64 store-width fix. On amd64 it changes
nothing. There is no backend fix to pick up.

The pin already contains everything on the `dev` branch (which upstream merged into
`master` before the pin): the `simplcfg` pass, if-conversion RFC 4 (`cmov`), the
negated-conditions rework, the `usewidthle`/`defwidthle` exponential fixes, `amd64_win`.
None of the "fix exponential behaviour" commits is open against us.

**The one exception, and why it does not apply.** Branch `loopopt` (head `5370616f`,
2026-05-05, off `dev`; **not merged to `master`**) carries "Simple Inner Loop
Optimzation" — 224 lines in a new `loopopt.c`: multiplication-by-induction-variable
strength reduction, and hoisting of an address base into a phi. It is restricted to
loops with a **single body block**, induction variables starting at 0 with increment 1.
It is exactly the shape that would help an address-arithmetic inner loop. Section 4
shows we have almost none of those, and the ones we have are already nearly
register-resident. Adopting it means vendoring an unmerged pass, which is a pin
divergence (and re-application burden at every future bump) for a measured ceiling
below 1 percentage point. Not worth it.

---

## 2. THE ARTIFACT — one build, and it links

No `elmc.s` survived the container restart (`/tmp` was empty), so it was rebuilt once,
from this tree, by the `--verify` chain's own front half:

```
RUN_STACK_KB=131072 node osier-compiler/run.js --batch /tmp/w776/emit.json
vendor/qbe/qbe /tmp/w776/emit1.ssa > /tmp/w776/elmc.s
cc /tmp/w776/elmc.s -o /tmp/w776/elmc -lc -lm
```

| stage | wall | product |
| --- | --- | --- |
| emit (node, DEV `compiler.js`) | 261 s | `emit1.ssa` 100,047,952 B, **8,364 functions** |
| `qbe` (no flags) | 57 s | `elmc.s` **111,821,208 B**, 5,675,060 instructions |
| `cc` | 6 s | `elmc` 27,713,656 B, ELF x86-64 PIE, exit 0 |

Sizes sit within 0.07% of w765's run of the same chain (`f6bcfe4`: 99,991,678 B /
111,750,943 B / 27,700,440 B), which is the tree difference, not a drift. The
**percentages** below are w765's profile of `emit₂` (`tools/qbe/profiles/
elmc-native-emit2.report.txt`); the **instruction counts** are from this `.s`. Applying
one to the other is sound because the function bodies are the same programs — the
0.07% size delta is the whole disagreement.

`tools/qbe-build.sh` exits 0 (gate): `cc -std=c99 -g -Wall -Wextra -Wpedantic`, 32 TUs,
~3 s.

---

## 3. SPILL DENSITY

Whole program: **992,259 stack-slot accesses in 5,675,060 instructions = 17.48%**, and
**8,168 of 8,364 functions (97.7%)** touch a slot at least once. Median frame 96 bytes,
mean 241, p90 296. **8,313 of the 8,364 functions contain their own `alloc8`** — the
frame is not QBE's doing, it is emitted by the Mid lowering.

| seat | share of hour | insns | slot ops | % of insns |
| --- | --- | --- | --- | --- |
| `Rt.gcMarkPtr` | 14.12% | 371 | 52 | 14.0 |
| `Rt.=` | 12.77% | 1,454 | 234 | 16.1 |
| `Rt.gcAlloc` | 7.05% | 841 | 118 | 14.0 |
| `Rt.char-code` | 6.42% | 191 | 24 | 12.6 |
| `Rt.conFill` | 5.34% | 200 | 42 | 21.0 |
| `Dict.balance` | 5.04% | 1,288 | 285 | **22.1** |
| `Rt.vecStoreYoung` | 3.74% | 151 | **0** | 0.0 |
| `Rt.gcScanValueArray` | 3.63% | 100 | 16 | 16.0 |
| `Dict.insertHelp` | 3.47% | 739 | 146 | 19.8 |
| `Rt.gcSweep` | 3.29% | 124 | 5 | 4.0 |
| `Prelude.cmpStrBytes` | 2.98% | 240 | 39 | 16.2 |
| `Rt.allocKind` | 2.70% | 208 | 26 | 12.5 |
| `Rt.con` | 2.14% | 209 | 35 | 16.7 |
| `Rt.gcMarkValue` | 2.08% | 70 | 9 | 12.9 |
| `char-code.curried` | 1.04% | 33 | 15 | **45.5** |

### Whose slots are they? (the measurement that decides the verdict)

A slot access in the `.s` is one of two things: a **cell the IL asked for** (the
lowering's `alloc8 40` + `storel %t, %s2` / `loadl %s2`), or a **slot QBE's register
allocator invented** (spill.c). They are distinguishable: replay the function alone
through `qbe -dS` and the "After spilling" IL names every spill slot, while the
`alloc8` region stays `S0`-relative.

| seat | slot refs | IL cells | QBE spills | spill slots |
| --- | --- | --- | --- | --- |
| `gcMarkPtr` | 51 | 40 (78%) | **11 (22%)** | 6 |
| `Rt.=` | 230 | 145 (63%) | 85 (37%) | 40 |
| `gcAlloc` | 115 | 57 (50%) | 58 (50%) | 22 |
| `Dict.balance` | 285 | 158 (55%) | 127 (45%) | 27 |
| `conFill` | 42 | 28 (67%) | 14 (33%) | 4 |
| `Dict.insertHelp` | 146 | 105 (72%) | 41 (28%) | 11 |
| `gcScanValueArray` | 16 | 14 (88%) | 2 (12%) | 1 |
| `gcDrain` | 12 | 10 (83%) | 2 (17%) | 1 |
| `char-code` | 24 | **24 (100%)** | **0** | 0 |
| `con`, `gcMarkValue`, `symEq`, `vecStoreYoung` | 35 / 9 / 6 / 0 | **all** | **0** | 0 |

Weighted over those 17 seats — **78.3% of the hourly samples**:

* **QBE's allocator: 2.96 percentage points of the hour ≈ 163 s of 5,515.**
* **The IL's own cells: 8.54 points ≈ 471 s.**

Two thirds of the slot traffic is the representation, not the backend. Four of the
top-14 seats spill *nothing at all*.

---

## 4. HOT-LOOP SHAPE

**The top three seats have no loop.** `gcMarkPtr` is 371 instructions across 30 basic
blocks and 15 calls with **zero backward branches**; `Rt.=` is 1,454 / 162 blocks / 47
calls; `gcAlloc` is 841 / 64 / 30. They are straight-line dispatch trees, called from
someone else's loop. So "do the hot seats spill per iteration" is the wrong question —
they pay **per call**.

**Almost nothing in this program has a loop.** 537 of 8,364 functions (6.4%) contain a
backward branch. Elm recursion compiles to calls (`tcall` where it can), not to loops.

Where loops do exist, the heads are mostly clean:

| loop | head insns | slot ops in head |
| --- | --- | --- |
| `gcSweep` `.Lbb578860` | 32 | **0** (register-resident) |
| `gcDrain` `.Lbb578838` | 24 | 1 |
| `conFill` `.Lbb579140` | 10 | 1 |
| `gcScanValueArray` `.Lbb578653` | 57 | 8 (14%) |
| `cmpStrBytes` `.Lbb550102` | 34 | 10 (29%) |

### One concrete example — the loop that feeds the 14% seat

`Rt.gcMarkRoots`'s worker-list walk, `.Lbb578622`. This is where `gcMarkPtr` and
`gcScanValueArray` are entered from, 33 instructions per iteration:

```
.Lbb578622:
	cmpq $0, %r14            ; is the work-list node nil?
	setnz %al                ;   ... as a BOXED BOOLEAN
	movzbl %al, %eax
	movslq %eax, %rax
	cmpl $0, %eax            ; ... then unbox it to branch
	jz .Lbb578628
	movq %r14, %rax
	movq 8(%r14), %r14       ; r14 = node.next
	movq %rax, %rsi
	addq $24, %rsi           ; &node.value
	movq %rsi, %rcx
	shlq $3, %rcx            ; i61 tag round trip
	movq %rcx, %rdx
	sarq $3, %rdx
	cmpq %rdx, %rsi          ; overflow assert -> die
	jnz .Lbb578627
	movq %rcx, -32(%rbp)     ; <-- slot store
	movq (%rax), %rdx
	movq %rdx, %rax
	shlq $3, %rax            ; second tag round trip
	movq %rax, %rcx
	sarq $3, %rcx
	cmpq %rcx, %rdx          ; second assert
	jnz .Lbb578626
	movq %rax, -24(%rbp)     ; <-- slot store
	movl $2, %ecx
	movq %r12, %rdx
	movq %r12, %rsi
	movq %rbx, %rdi
	callq q_Rt_x2egcScanValueArray
	movq %rax, -32(%rbp)     ; <-- slot store
	movq %r14, (%r15)
	jmp .Lbb578622
```

Read the arithmetic: **33 instructions per iteration, 3 slot accesses, 1 call.** Of the
33, **6 are a null test** (`cmp/setnz/movzbl/movslq/cmpl/jz` — `testq %r14,%r14; jz`
would be 2), **5 are the i61 tag round trip** (`shlq $3 / sarq $3`) and **2 more are its
overflow asserts**. 13 of 33 = **39% of the loop is representation bookkeeping**, and
the spill traffic is one access per 11 instructions. This loop is not spill-bound; it
is *boxing*-bound.

That is the shape everywhere. Weighted over the profile (95.6% of samples):

| executed-instruction term | share of the hour |
| --- | --- |
| `mov*` (of which `movq` 34.6) | **47.3%** |
| `cmp`/`test` | 9.8% |
| `j*` | 9.2% |
| `set*` | 4.6% |
| `leaq` | 4.1% |
| `callq` | 3.4% |

and inside `movq`: reg→reg **12.11%**, slot→reg 3.80%, reg→slot 6.01%, imm→slot 3.29%,
mem→reg 5.43%, reg→mem 2.69%, `leaq` of a stack cell 1.77%.

The boolean/cell tax is measurable on its own: `set*` + `movzbl` + `movslq` together are
**13.3% of the hour (~733 s)**, and `shlq $3`/`sarq $3` are another 2.7% (~147 s).
None of that is QBE's; it is the lowering's boxed `val` leaking into machine code.

---

## 5. FLAGS — nothing is disabled

* `tools/qbe-build.sh` drives upstream's POSIX Makefile with
  `cc -std=c99 -g -Wall -Wextra -Wpedantic`. It passes no codegen option and sets no
  environment that reaches codegen. There is no `-O`: **QBE has no optimisation level.**
* Every call site invokes the backend bare — `qbe-mk.sh:89` and `qbe-selfhost.sh:252`
  are `"$QBE" "$SSA" > out.s`. No flags, no flags file.
* QBE's pass table (`vendor/qbe/main.c:6-18`) is always-on: parse, mem, ssa, copy,
  gvn/gcm, if-conversion, ABI lowering, isel, liveness, spilling, regalloc. The `-d`
  letters only **print** a pass; none disables one.

So the whole pipeline an upstream `master` build would run, we run. The gap is not
configuration.

---

## 6. VERDICT — MIXED, with a decisive split

* **Not spill-bound.** The top three seats have no loops at all, and where loops exist
  the heads are register-resident (`gcSweep` 0 slot ops in 32 instructions). QBE's own
  spilling is **~3% of the hour**.
* **Not an upstream gap.** One arm64 commit since the pin; the one unmerged branch
  (`loopopt`) targets a loop shape that is 6.4% of this program's functions and none of
  its hot seats.
* **It is per-call cost of the word-arm representation**, emitted faithfully: a 40-byte
  cell frame in 8,313 of 8,364 functions, arguments stored into cells and reloaded,
  every intermediate stored to a cell (8.5 points), boxed booleans (13.3 points), tag
  round trips (2.7 points), a shadow-stack push/pop through the global `rt_glob+8` on
  every call, and calls through 33-instruction curried trampolines (`char-code.curried`
  alone 1.04%; all curried wrappers 1.75%).

## 7. The worth-it call

| lever | measured ceiling | verdict |
| --- | --- | --- |
| bump the pin to `master` | **0** — the single commit is arm64-only | do nothing |
| vendor `loopopt` (224 unmerged lines) | <1 pp; our loops are not its shape | **no** |
| QBE peephole: fold `addr S0; add K` → one `leaq` | 64,818 triples; weighted 1.40 pp of instructions, ~⅔ recoverable ≈ **0.9 pp** | marginal |
| QBE: fold redundant store→load | 16,218 pairs globally; in the hot seats only **0.13 pp** | not worth it |
| QBE: better coalescing of reg→reg moves | 12.11 pp, but most is ABI argument setup; a perfect allocator might take a third ≈ 4 pp | speculative |
| **all QBE-internals work together** | **~3–5 pp ≈ 3–4.5 min of 92** | **not the lever** |
| the representation / calling convention (other lane) | GC 32.7 + equality 18.6 + allocation 15.8 = **67% of the hour** | this is the lever |

**Recommendation: do not dispatch QBE-internals work.** Every hour spent inside
`vendor/qbe` buys at most ~3 minutes of a 92-minute compile, and it is bought against a
maintenance cost — a pin divergence the `copy.c` and `tcall` patches already show is
painful at every bump. The measurement says the remaining 27 minutes of movable time are
in the boxed representation and the per-call cell frame, which is the perf lane's work and
not the backend's.

---

## 8. Reproduction

```bash
# 0. gate
bash tools/qbe-build.sh                                   # rc 0

# 1. the artifact (one emit, ~4.5 min; one qbe, ~1 min)
mkdir -p /tmp/w776
jq --arg out /tmp/w776/emit1.ssa --arg entry NativeMain.main \
   '.groups[0].output=$out | .groups[0].entry=$entry' \
   osier-compiler/selfhost/manifest.json > /tmp/w776/emit.json
RUN_STACK_KB=131072 node osier-compiler/run.js --batch /tmp/w776/emit.json
vendor/qbe/qbe /tmp/w776/emit1.ssa > /tmp/w776/elmc.s
cc /tmp/w776/elmc.s -o /tmp/w776/elmc -lc -lm                # rc 0

# 2. the census over the whole .s (slot = a negative offset from %rbp/%rsp;
#    functions delimited by `.size NAME, .-NAME`)
python3 tools/qbe/codegen-census.py census /tmp/w776/elmc.s 25
#    -> functions=8364 insns=5675060 slot_ops=992259 (17.48%) funcs_with_loop=537

# 3. the split: replay ONE function through qbe's own spill printer
python3 tools/qbe/codegen-census.py split /tmp/w776/emit1.ssa \
    q_Rt_x2egcMarkPtr q_Rt_x2e_x3d q_Rt_x2egcAlloc q_Dict_x2ebalance
#    -> gcMarkPtr: slotrefs=51 IL-cells=40 (78%) qbe-spills=11 (22%)
#    "After spilling" names every spill slot (S10..S20); the IL's own alloc8
#    region stays S0-relative.
```

`tools/qbe/codegen-census.py` is the instrument for every number here. The split
mode writes `/tmp/codegen-census-one.ssa` and runs `vendor/qbe/qbe -dS` on it, so
it needs `tools/qbe-build.sh` to have run first.

Caveats, stated plainly. (i) The profile weights are w765's `emit₂` at `f6bcfe4`; the
instruction counts are this tree's at `b79b837`. The same chain, 0.07% apart — but a
different binary, so the weighted percentages in §3/§4 are a *product* of two runs, not a
single measurement. (ii) Weighting assumes a function's samples spread evenly over its
static instructions; cold `die`/assert arms inflate their functions slightly (the `ud2`
rows). (iii) The `-dS` split classifies an `alloc8` region against spill slots; a
function with two or more `alloc8`s would make `S0` ambiguous — every seat in the table
has exactly one.
