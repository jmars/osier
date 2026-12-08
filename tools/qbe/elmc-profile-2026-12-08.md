# Where `emit₂` spends its hour — the MEASURED native profile (2026-12-08)

**This file supersedes `elmc-profile-2026-12-05.md` as the answer to "where does
the hour go", and it corrects that file's workload.** The 12-05 anatomy profiles
`nested.elm` — ONE 12-line source — so it measures the compile's FIXED term (the
corpus + `runtime.mid` pipeline) and nothing else. The hour that `--verify`
pays is not that: it is `emit₂`, the native self-compile of the 90-source
selfhost into a 99,991,678-byte artifact. That run had never been profiled.
The 12-05 file's ratio table is still true OF ITS WORKLOAD; it is not a model of
the hour, and every plan step ranked by it was ranked by a proxy.

Measured by w765 on branch `cnc/wt/w765` (base = main `f6bcfe4`), worktree
`/workspace/.cnc/wt/w765`, load 4.6 at start / 4.0 at end, `nproc` 32.

---

## 1. The run

Everything below is one run, and the run is the compiler's own workload:

```
# 1. emit₁ — the node lane's stock emit of the selfhost manifest
jq --arg out /tmp/w765/emit1.ssa --arg entry NativeMain.main \
   '.groups[0].output=$out | .groups[0].entry=$entry' \
   osier-compiler/selfhost/manifest.json > /tmp/w765/emit.json
RUN_STACK_KB=131072 node osier-compiler/run.js --batch /tmp/w765/emit.json
    -> 254 s, 99,991,678 B, sha256 179e0f2a…cf395

# 2. a SECOND elmc from the SAME emit₁, with the sampling shim linked in
vendor/qbe/qbe /tmp/w765/emit1.ssa > /tmp/w765/elmc.s          # 62 s, 111,750,943 B
cc -O2 -c tools/qbe/prof.c -o /tmp/w765/prof.o
cc /tmp/w765/elmc.s /tmp/w765/prof.o -o /tmp/w765/elmc-prof -lc -lm
    -> 27,700,440 B (the DEFAULT link of the same emit₁ is 27,699,328 B;
       identical symbol table, 6 bytes of linker metadata apart)

# 3. emit₂ under the profiler
AOTRUN_ARGV=1 QBE_HEAP_MB=32768 \
QBE_PROF_OUT=/tmp/w765/emit2.prof QBE_PROF_HZ=500 \
  /tmp/w765/elmc-prof NativeMain.main --ssa NativeMain.main /tmp/w765/run.manifest
    -> exit 0, "elmc: wrote 1 outputs", WALL 5,515 s (91.9 min), 99.93% CPU
    -> emit₂ 99,991,678 B, sha256 179e0f2a…cf395 == emit₁, byte for byte

# 4. resolve
tools/qbe/prof-report.sh /tmp/w765/elmc-prof /tmp/w765/emit2.prof 40
```

The dump: `# qbe-prof v1 hz=500 ring=4194304 samples=2755699 dropped=0`.
2,755,699 samples / 500 Hz = **5,511.4 CPU-seconds**, against 5,515 s wall — so
essentially all of the wall clock is on-CPU and the percentages below are
percentages of the whole hour (ITIMER_PROF does not see blocked time, and there
is none to see).

**The shim did not perturb the answer.** It was linked in and the emit still
reproduced `emit₁` byte for byte, so this is a profile of a *correct* run, not
of a run that fell over somewhere and spent its time in the exit path.

**HZ is 500, not the 1000 default, and that is load-bearing.** `prof.c`'s ring
holds 4,194,304 samples = **70 minutes at 1 kHz**; emit₂ is 92 minutes, so a
1 kHz run silently keeps only its LAST 70 minutes (`dropped=` says so, and a
`dropped>0` profile is the tail, not the run). 500 Hz gives 139.8 min of
capacity and a 4 ms resolution. It filled to 2.76 M of 4.19 M, `dropped=0`.

---

## 2. The top 40

Raw table: `tools/qbe/profiles/elmc-native-emit2.report.txt` (all 1,875
resolved symbols: `…-full.txt`). Cumulative 91.31%; the remaining 8.69% is
1,835 symbols of ≤0.23% each.

| % | cum% | symbol |
| --- | --- | --- |
| 14.12 | 14.12 | `q_Rt.gcMarkPtr` |
| 12.77 | 26.89 | `q_Rt.=` |
| 7.05 | 33.93 | `q_Rt.gcAlloc` |
| 6.42 | 40.35 | `q_Rt.char-code` |
| 5.34 | 45.69 | `q_Rt.conFill` |
| 5.04 | 50.73 | `q_Dict.balance` |
| 3.74 | 54.47 | `q_Rt.vecStoreYoung` |
| 3.63 | 58.10 | `q_Rt.gcScanValueArray` |
| 3.47 | 61.57 | `q_Dict.insertHelp` |
| 3.29 | 64.86 | `q_Rt.gcSweep` |
| 3.19 | 68.05 | `_dl_mcount_wrapper@GLIBC_2.2.5` (a libc TEXT sample: see §5) |
| 2.98 | 71.03 | `q_Prelude.cmpStrBytes` |
| 2.70 | 73.73 | `q_Rt.allocKind` |
| 2.14 | 75.87 | `q_Rt.con` |
| 2.08 | 77.96 | `q_Rt.gcMarkValue` |
| 1.35 | 79.31 | `q_Rt.gcDrain` |
| 1.29 | 80.60 | `q_Dict.RBNode_elm_builtin` |
| 1.13 | 81.73 | `q_Rt.symEq` |
| 1.04 | 82.77 | `q_char-code.curried` |
| 0.77 | 83.55 | `q_Rt.toI32` |
| 0.76 | 84.30 | `q_Dict.get` |
| 0.64 | 84.94 | `q_Prelude.compare` |
| 0.61 | 85.55 | `q_Rt.applyGo` |
| 0.61 | 86.17 | `q_Rt.number?` |
| 0.51 | 86.68 | `q_Prelude.GT` |
| 0.39 | 87.07 | `q_Rt.gcScavCopyWords` |
| 0.37 | 87.44 | `q_Dict.foldl` |
| 0.36 | 87.80 | `q_Array.get` |
| 0.34 | 88.14 | `q_Prelude.LT` |
| 0.33 | 88.48 | `q_Rt.allocCons` |
| 0.33 | 88.81 | `q_Rt.cons` |
| 0.33 | 89.14 | `q_Rt.string?` |
| 0.32 | 89.46 | `q_Rt.gcScavPtr` |
| 0.31 | 89.77 | `q_Rt.+` |
| 0.29 | 90.06 | `rt_glob_addr` |
| 0.27 | 90.33 | `q_Dict.insert` |
| 0.26 | 90.59 | `q_JsArray.copySlots` |
| 0.25 | 90.85 | `q_Array.getHelp` |
| 0.24 | 91.09 | `q_Rt.apply` |
| 0.23 | 91.31 | `q_Rt.deepEq` |

**Not one compiler pass is in the top 40.** Not one is above 0.10%. The whole
top of the table is the Mid RUNTIME's own surface: the collector, the
allocation path, structural equality, `Dict`, and the arithmetic/char prims.

---

## 3. The plan's buckets — R / F / W, and the substrate

`handoff-elmc-speed-plan` §C 0.2 asks the profile to answer by defun which share
is R (the `runtime.mid` check+lower pipeline), F (the front end over 90
sources), or W (the whole-program set). Bucketed sum over ALL 1,875 symbols
(raw table and the rule: `tools/qbe/profiles/elmc-native-emit2-passes.txt`):

| bucket | samples | % | ≈ seconds of 5,515 |
| --- | --- | --- | --- |
| **R** `Mid.RtLang.{Check,LowerToIr,Parse,Ast}` + `Mid.Rt.load/parse` | 3,883 | **0.14** | 7.8 |
| **F** parse / lift / env / `Type.*` / `Mid.FromAst` / `Mid.TaintCheck` | 37,354 | **1.36** | 74.7 |
| **W** `Mid.Qbe.*` / `Mid.QbeModule` / `Mid.Audit` / `Mid.Ir` | 21,711 | **0.79** | 43.4 |
| **A** SUBSTRATE: `Rt.*` prims, GC, `Dict`, `Prelude`, curried, libc | 2,689,519 | **97.60** | 5,379.0 |
| ? | 3,232 | 0.12 | 6.5 |
| **R+F+W — every pass function the plan proposes to optimise** | 62,948 | **2.28** | **125.9** |

The runtime pipeline is **0.14%** of the hour. The plan's premise — "the fixed
term is R, the 28-struct table rebuilt per access, the duplicate `programPair` —
so 60 of ~65 minutes are R" — is **falsified by measurement**: it was carried
over from the `nested.elm` profile (where Check really was ~15%) and from the
val-arm node profile (84%), and w652/w659/w760 had already taken it apart on the
node lane (1.1%). On the native hour it is 7.8 seconds.

## 4. The substrate, split — what the hour actually is

| % | ≈ s | term |
| --- | --- | --- |
| 32.71 | 1,803 | **GC**: `gcMarkPtr` 14.12, `gcAlloc` 7.05, `gcScanValueArray` 3.63, `gcSweep` 3.29, `gcMarkValue` 2.08, `gcDrain` 1.35, scavenge 0.71 |
| 18.63 | 1,027 | **equality / compare**: `Rt.=` 12.77, `Prelude.cmpStrBytes` 2.98, `symEq` 1.13, `Prelude.compare/GT/LT` 1.49, `deepEq` 0.23 |
| 15.81 | 871 | **allocation / cons / apply**: `conFill` 5.34, `vecStoreYoung` 3.74, `allocKind` 2.70, `con` 2.14, `cons`/`allocCons` 0.66, `apply*` 0.85, … |
| 11.92 | 657 | **Dict/Set**: `balance` 5.04, `insertHelp` 3.47, `RBNode` 1.29, `get` 0.76, `foldl` 0.37, `insert` 0.27 |
| 9.00 | 496 | **prim calls**: `Rt.char-code` 6.42 (+`char-code.curried` 1.04), `toI32` 0.77, `number?`/`string?` 0.94 |
| 3.53 | 195 | libc text (see §5) |
| 2.50 | 138 | other `Rt.*` runtime prims |
| 1.75 | 97 | curried prim wrappers (`string?.curried`, `bitwise-and.curried`, `<-address.curried`, …) |
| 1.35 | 75 | F |
| 1.28 | 70 | small core-lib functions (`Array.get`, `Maybe`, …) |
| 0.79 | 43 | W |
| 0.14 | 8 | R |

**The five biggest terms are 88.08% (4,854 s of 5,511).** That is the queue.

---

## 5. The instrument, and the three things not to misread

`tools/qbe/prof.c` is a PC sampler: it records the interrupted PC and nothing
else. So:

* **No callers.** "`Rt.=` is 12.77%" does not say who compares. Two call sites of
  one primitive merge, and the allocation a pass triggers is charged to
  `gcAlloc`/`gcMarkPtr`, not to the pass. This is why §3's 2.28% for R+F+W is a
  share of *their own instructions* and NOT a bound on what deleting a pass
  would save — the honest bound has to carry the allocation the pass causes.
  It is still a decisive bound here: the passes' own instructions are 126 s of
  a 5,515 s run, so even if a deleted pass caused 10x its own instruction count
  in substrate work, no single one of them can be more than a few percent.
* **`_dl_mcount_wrapper@GLIBC_2.2.5` is not a function of ours.** libc ships no
  static symtab, so `prof-report.sh` resolves libc text to the nearest
  *dynamic* symbol and that is the one it lands on. Read the row as "3.19% of
  samples were inside libc" (memcpy/malloc/free/write paths; the rows that do
  name `malloc`/`free` are the few addresses that fall after those dynsyms).
* **No `??` rows.** Every sample resolved inside a known image; the table's
  remaining 8.69% is real symbols, not a resolution hole.

## 6. THE VERDICT, by the plan's own rule

The plan (§C 0.2) wrote the rule before the measurement: *"a top-40 that is all
`Rt.*` allocation seats + `Dict` compare + apply (the #696/#401 shape) — then
the per-alloc term dominates, Phases 1a-1c are not the lever, STOP at Phase 3's
decision."*

The top-40 is exactly that shape. Concretely, measured: the substrate is 97.6%
of the hour, the pass functions are 2.28%, R is 0.14%, and the top-40 contains
no pass function at all. **Phases 1a (one struct table per `lowerAll`), 1b (the
duplicate `programPair`) and 1c (the second inference) are not the lever, and
should not be dispatched as speed work.** They remain correct hygiene with their
own byte-identity oracles; they will not move a 92-minute run by more than a
couple of minutes' worth of noise, and the numbers above say so before anyone
writes the code.

Phases 2 (the node-lane artifact cache) and 3 (re-measure) are unaffected: they
optimise `emit₁` (~254 s), a different lane.

**What the numbers DO name, in measured order** — and this is the hand-over to
the perf lane, which owns exactly this surface:

1. **GC 32.71%** — and within it `gcMarkPtr` 14.12%, which is O(heap-marked):
   with the non-moving collector every collect marks and sweeps the allocation
   high-water (7.57 GB, `GC-NURSERY-MEASUREMENT.md`), and the nursery that
   measurement already built (opt-in `QBE_MIDGC_YOUNG=1`) cut that frontier
   13.0x. **This profile is the independent cost side of that already-measured
   win**: it says the term the nursery attacks is the single largest one in the
   hour. Nothing here says the nursery is safe by default — that is the GC
   lane's decision and its own gate.
2. **Structural equality / compare 18.63%** (`Rt.=` alone 12.77%) — the #401
   shape, at scale.
3. **Allocation 15.81%** (`conFill`+`vecStoreYoung`+`con`+`allocKind`) — #696.
4. **`Dict` 11.92%** (`balance` 5.04 + `insertHelp` 3.47 = the red-black tree
   under every `Set`/`Dict` operation) — #401, and note w760's negative result
   (`Peephole`'s `Set` unions are mostly over empty operands) does not touch
   this: this is the whole program's Dict traffic, wherever it is.
5. **`Rt.char-code` 6.42% + `char-code.curried` 1.04% = 7.5%** in character
   decoding — a prim-call/pipeline cost, not a GC one, and the one term here
   that the earlier profiles did not name at all.

**Cross-lane corroboration, which is the reason to trust the shape**: the node
lane's profile of the SAME workload (w760, V8 `--cpu-prof`, 272,868 samples)
says GC 25.7%, `Dict.insertHelp` 9.9%, `_Utils_cmp`+`_Utils_eqHelp` 12.8%,
`A2`+`A3`+`A5` 13.3%. Two different runtimes, two different collectors, two
different compilers' worth of overhead — and the same four terms at the same
magnitudes. The hour is the Elm substrate, in both lanes.

---

## 7. Reproduction, now one branch

`tools/qbe-bootstrap.sh --verify` carries the shim as an opt-in hook (the same
`QBE_PROF=1` spelling `tools/qbe/qbe-mk.sh` has had all along); the DEFAULT link
is byte-for-byte what it was:

```
QBE_PROF=1 \
QBE_PROF_OUT=/tmp/emit2.prof QBE_PROF_HZ=500 \
QBE_BOOTSTRAP_WORK=/tmp/w765 \
  tools/qbe-bootstrap.sh --verify
tools/qbe/prof-report.sh /tmp/w765/verify/elmc /tmp/emit2.prof 40
```

(HZ below 1000 is required for a run longer than 70 minutes — see §1. The cost
is one 92-minute run; nothing else in the tree links `prof.c`.)

## 8. Artifacts

| file | what |
| --- | --- |
| `profiles/elmc-native-emit2.prof.gz` | the raw dump (2,755,699 PC samples + `/proc/self/maps`) |
| `profiles/elmc-native-emit2.report.txt` | `prof-report.sh` top-40, verbatim |
| `profiles/elmc-native-emit2-full.txt` | all 1,875 resolved symbols (the bucket sums' evidence) |
| `profiles/elmc-native-emit2-passes.txt` | the R/F/W/substrate tables and their rule |
