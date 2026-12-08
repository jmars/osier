# Where a native self-compile spends its time — the MEASURED anatomy (2026-12-05)

> **SUPERSEDED (2026-12-08) — read `elmc-profile-2026-12-08.md` for the hour.**
> This file profiles `nested.elm`, a ONE-source workload, i.e. the compile's
> FIXED term (the corpus + `runtime.mid` pipeline) and not `emit₂`, which is the
> ~92-minute self-compile of the 90-source selfhost. Its ratios are true of its
> workload; they are not a model of the hour, and the plan steps ranked by them
> (the struct-table hoists) measured 0.14% of `emit₂`. The 12-08 file is the
> same instrument on `emit₂` itself, with `dropped=0`.

The question: `--verify` is ~65 min and an `elmc nested.elm` compile was measured
at ~61 min (w625 / ledger #1283), so the self-host loop is unusable. The w647 plan
(`handoff-elmc-speed-plan`) found ONE algorithmic case by reading the code — the
28-struct layout table rebuilt per field access — and proposed a bag of hoists.
This file is the other half: what the two lanes' CPU actually looks like, ranked,
so the fixes become a queue ordered by MASS instead of by what we noticed.

Two lanes are profiled on the SAME workload, because the native lane is a
compiled version of the node lane's pipeline: the differences between the two
tables are exactly the per-call overhead the compiled lane adds.

**The workload.** `--batch` with a ONE-SOURCE manifest,
`tests/elm-fixtures/nested.elm`, entry `Nested.main`. That is the smallest
workload that still pays the FIXED term (the corpus + `runtime.mid` pipeline run
unconditionally; the fixture's own 12 lines are noise), so its ratios are the
fixed term's ratios.

---

## 1. The node lane (V8, `--cpu-prof`)

`RUN_STACK_KB=131072 RUN_STACK_KB_DONE=1 node --stack-size=131072 --cpu-prof … run.js --batch <one-source manifest>`
— 210,691 samples, 220.6 s wall at loadavg 23 (the wall is contended; the RATIOS
are the datum).

⚠ The FIRST attempt profiled the parent and reported 100% `spawnSync`: run.js
re-execs itself for `RUN_STACK_KB`, so the profiled process must be the CHILD
(`RUN_STACK_KB_DONE=1` plus `--stack-size` on node's own argv). A profile of the
wrong half of a re-exec looks like a finding.

Method: samples are attributed to the nearest NAMED Elm function ancestor, so
Elm's own runtime shims (`A2`..`A8` apply/curry, `_Utils_eq`, `_List_Cons`) are
charged to their caller instead of forming a phantom top row. The raw self-time
table is given too.

### 1.1 Self time (raw)

| % | symbol |
| --- | --- |
| 46.8 | `(anon)` — anonymous closures, dominated by the lambda bodies inside `Check.structsFold` |
| 9.3 | `_Utils_eq` (structural `==`) |
| 8.8 | `A2` (Elm's 2-arg apply shim) |
| 4.2 | `A5` |
| 4.0 | `Mid.RtLang.Check.duplicateMemberName` |
| 3.9 | `_List_Cons` |
| 3.7 | `_Utils_eqHelp` |
| 3.1 | GC |
| 1.9 | `A3` |
| 1.6 | `Check.memberFieldNames` |
| 1.4 | `A4` |
| 1.3 | `_Utils_cmp` |
| 0.9 | `F2`, 0.8 `F` (one-arg wrappers) |
| 0.7 | `Check.firstRepeat`, 0.7 `Check.widthSizeAlign` |

`A2+A3+A4+A5+A6+A8` = **17.1%**, `_Utils_eq+_Utils_eqHelp` = **13.0%**,
`_Utils_cmp` 1.3% — i.e. ~31% of the node lane is the Elm ABI's own calling and
equality overhead.

### 1.2 By responsible function

| % | function |
| --- | --- |
| 50.5 | `Mid.RtLang.Check.structsOf` |
| 16.8 | `Check.firstRepeat` |
| 10.2 | `Check.duplicateMemberName` |
| 5.7 | (top-level driver / unattributable) |
| 4.1 | `List.concat` |
| 3.9 | `List.reverse` |
| 1.3 | `Check.structNames` |
| 1.0 | `lowerKeys` |
| 0.8 | `Check.structValFieldWords` |
| 0.5 | `Check.structUnrooted` |
| 0.4 | `Check.widthSizeAlign`, 0.4 `Check.memberFieldNames` |

### 1.3 Per pass

| % | pass |
| --- | --- |
| **81.1** | **`Mid.RtLang.Check.*` — the layout-table machinery (reached from BOTH the checker and the lowerer)** |
| 5.7 | driver / unattributable |
| 0.4 | peephole + emit |
| 0.4 | lower |
| 0.3 | parse |
| 0.2 | infer / typecheck (both inferences together) |
| 0.1 | lift/collect, 0.1 fromast, 0.1 affine, 0.04 defunc |

(plus `List.concat` + `List.reverse` ≈ 8%, unattributed only because their caller
frame is anonymous — by call shape they are inside `structsFold`'s assembly, so
the layout machinery is ≈89% of the compile.)

### 1.4 The finding

`Check.structsOf` (`Check.elm:1686`) is a **full 28-struct layout rebuild per
call**: `structNames decls` (`:1691`) plus `structsFold` over every declaration,
and per struct `duplicateMemberName` (`:2280` → `firstRepeat` `:2295`), which is
**O(fields²)** — `firstRepeat` tests `List.member` (`_Utils_eq`) for every name.
Every table reader rebuilds it:

```
fieldInfo            -> Check.fieldOffset st.decls    (LowerToIr.elm:3568)
sizeof               -> Check.sizeofStruct st.decls   (:2640 :2653 :3821 :4517 :4540)
MUnion field walk    -> Check.fieldOffset/fieldWidth  (:3918 :3926 :3978 :4005)
structRootPushes     -> Check.structValFieldWords     (:4150)
```

twelve sites in `LowerToIr`, over ~2,000 `.field` accesses in `runtime.mid`
(1,969 measured on non-comment lines) — and the checker itself builds the table
again in `declCheck`.

**Classification: ALGORITHMIC.** A whole-data-structure walk (plus an O(n²)
duplicate-name check) executed per operation, where one walk per compile would
do. It is not constant overhead: it is the same table computed thousands of
times.

Everything the plan proposed to shave (`infixTableOf` per unit, the second
inference, the duplicate `programPair`) is below the noise floor of THIS
measurement on the node lane.

---

## 2. The native lane (`tools/qbe/prof.c`, ITIMER_PROF 1 kHz)

The compiler under the profiler is the one this tree emits: emit₁ (node lane,
`selfhost/manifest.json`) → `vendor/qbe/qbe` → `cc … -lc -lm`, with
`tools/qbe/prof.c` linked in (`cc -O2 -c prof.c`; the artifact itself is
`cc` at its DEFAULT optimisation level, which is **-O0** — see Q0 below).

    AOTRUN_ARGV=1 QBE_HEAP_MB=16384 QBE_ENTRY=Nested.main \
      QBE_PROF_OUT=… elmc-prof NativeMain.main --ssa Nested.main <one-source manifest>

**MEASURED:** 569,842 samples, `dropped=0`, wall **570.3 s**, loadavg 6.71
(1 min) at start / 7.35 at end (32 cores, so ~¼ busy — a concurrently-running
neighbour unit, not shared-CPU), output **1,730,045 B**, and the output is
**byte-identical to the node lane's** for the same workload
(sha256 `b02fcc98…`). Two consequences: the native lane reproduces the node
lane's artifact exactly at this scale (a cross-lane identity, not just a
self-consistency), and the smallest real compile is **570 s here**, not the
~61 min on record for w625's `elmc nested.elm` — that number was taken at
1.8–2.2x core load on a different revision, so the two are not directly
comparable, but ~10 min is what this tree costs on a quiet-ish box and it is
the number the next unit should re-measure rather than inherit.

### 2.1 Self time, top 30 (`prof-report.sh`)

The profiler samples the interrupted PC only — **cumulative time is NOT
measurable natively** (no stacks; `prof.c`'s own header says so: "WHAT IT
CANNOT SEE. Callers."). The `cum%` column `prof-report.sh` prints is a running
SUM of the rows above, not a call-tree cumulative. §1's node table is the only
place a real cumulative exists.

| % | symbol |
| --- | --- |
| 21.31 | `Rt.=` (structural equality) |
| 12.35 | `Rt.symEq` (symbol equality) |
| 9.99 | `Rt.gcAlloc` |
| 5.11 | `Rt.vecStoreYoung` |
| 4.35 | `Mid.RtLang.Check.membersWalk` |
| 3.54 | `Rt.conFill` |
| 3.17 | `Mid.RtLang.Check.membersOfDecl` |
| 2.55 | `Rt.allocKind` |
| 2.35 | `Mid.RtLang.Check.fieldSizeOf` |
| 1.63 | `Dict.balance` |
| 1.56 | `Rt.con` |
| 1.46 | `Prelude.member` |
| 1.44 | `Rt.char-code` |
| 1.27 | `Rt.bytesEqGo` |
| 1.27 | `Rt.allocCons` |
| 1.20 | `Dict.insertHelp` |
| 1.15 | `Rt.cons` |
| 1.14 | `Rt.applyGo` |
| 0.99 | `Rt.gcSweep` |
| 0.77 | `Check.fieldTySize` |
| 0.75 | `Rt.closureFill` |
| 0.67 | `Check.widthSizeAlign` |
| 0.65 | `Prelude.listRevGo` |
| 0.62 | `Check.layoutOf` (closure) |
| 0.59 | `Prelude.cmpStrBytes` |
| 0.56 | malloc |
| 0.56 | `Check.structsFoldAll` |
| 0.55 | `Rt.apply` |
| 0.55 | `Rt.applyPartGo` |
| 0.50 | `Check.wordIndexed` |

### 2.2 By bucket (all 923 resolved symbols)

| % | bucket |
| --- | --- |
| **71.3** | `Rt.*` — the runtime substrate: equality 33.7, allocation ≈ 25, GC ≈ 3, apply ≈ 2, arithmetic/other |
| **15.3** | `Mid.RtLang.Check.*` — the layout-table machinery |
| **9.1** | `Dict`/`Prelude`/`List`/`Set`/`Array` — the data structures those call |
| 1.5 | libc `malloc`/`free`/`memcpy` |
| 1.0 | parse (`Elm.Parser`, `ParserFast`, `Mid.RtLang.Parse`) |
| 0.6 | lower + peephole + print (`Mid.Qbe.Lower`, `Qbe.Print`, …) |
| 0.1 | infer/typecheck |
| 0.0 | lowerer (`Mid.RtLang.LowerToIr`), affine, defunc, lift, fromast |

### 2.3 Classification of the top 10

| # | symbol | pass / role | what it is doing | class |
| --- | --- | --- | --- | --- |
| 1 | `Rt.=` 21.3% | runtime substrate | Elm's `==` on boxed values: header dispatch, then a walk | **constant-overhead per call**, but its CALL VOLUME is algorithmic — `List.member` inside `firstRepeat` (`Check.elm:2295`) and every `Dict` lookup/insert |
| 2 | `Rt.symEq` 12.4% | runtime substrate | symbol/string equality (the common `==` arm) | same — one call per comparison; the count is the duplicate-name check + the string-keyed `Dict` |
| 3 | `Rt.gcAlloc` 10.0% | runtime substrate | bump allocator + promotion | **constant-overhead per allocation**; the allocation COUNT is what the algorithm makes (cons cells, tuples, boxed fields, the 28-entry table rebuilt) |
| 4 | `Rt.vecStoreYoung` 5.1% | runtime substrate | the store-with-write-barrier (young-gen bookkeeping) on every field store | constant-overhead per store |
| 5 | `Check.membersWalk` 4.4% | mid-c check (R) | lays out ONE struct's members, recursing per field (`:1877`) | **ALGORITHMIC** — a whole walk per layout; and the layout runs per table build |
| 6 | `Rt.conFill` 3.5% | runtime substrate | fills/boxes a constructor value | constant-overhead per box |
| 7 | `Check.membersOfDecl` 3.2% | mid-c check (R) | finds a struct's members by a LINEAR SCAN of every declaration (`:2253`), called from `structSizeOf` per nested/pointer field | **ALGORITHMIC** — O(decls) per nested field per layout |
| 8 | `Rt.allocKind` 2.6% | runtime substrate | reads a heap header's kind code | constant-overhead per access |
| 9 | `Check.fieldSizeOf` 2.4% | mid-c check (R) | one field's size+align, recursing into `fieldTySize`/`structSizeOf` (`:2089`) | **ALGORITHMIC** — recomputed per field per layout, never cached |
| 10 | `Dict.balance` 1.6% | data structure | RB-tree rebalance while the table is INSERTED into | **ALGORITHMIC** — 28 `Dict.insert`s per table build, and the table is rebuilt per access |

### 2.4 What the two lanes say together

The node lane can see stacks; the native lane can see only PCs. Read together
they answer the question the fixes should be ordered by:

* The node lane charges **81% of the compile to `Check.*`** and 87% cumulative
  to `Check.structsOf` — with the duplicate-name check (27%) and the layout
  walks inside it. That is the **algorithmic** driver, measured with callers.
* The native lane shows the SAME algorithm as **15.3% `Check.*` frames plus the
  substrate those frames burn**: 33.7% equality and ~25% allocation, which is
  what `List.member` on Strings, `Dict` insert/lookup on String keys, and the
  tuples/cons cells the fold allocates, look like once they are compiled and
  un-inlined.

So the native lane's cost is **not** a constant factor on top of the node lane's
(2.7x measured on this workload — 570 s vs ~210 s of CPU — not the ~17x the
`emit₂`/`emit₁` ratio suggested): it is the SAME algorithmic shape, with the
Elm runtime's boxing/allocation/equality costs made visible as separate frames
because there is no JIT to inline them away.

**Consequence for the queue: killing the per-access table rebuild does not
recover 15% (the Check frames). It targets the ~70% substrate those frames
drive.** That is the whole reason the fix is worth doing, and it is also why a
profile that only ranked SELF time would have pointed at `Rt.=` and concluded
"the runtime is slow" — the wrong conclusion.

---

## 3. The fix queue, ordered by mass

Each entry: what, why (the measurement), the file:line, and the class.

| # | fix | evidence | class | est. share |
| --- | --- | --- | --- | --- |
| **Q0** | Build the native lane at **-O2** instead of cc's default -O0 (`qbe-mk.sh`'s and `qbe-bootstrap.sh`'s `cc` line, and `stage-spike.sh`'s) | §2: the artifact under the profiler is -O0; the node lane is JIT-optimised, so the two lanes are not comparing like with like | constant-overhead | MEASURED SEPARATELY (§4) |
| **Q1** | **One struct table per `lowerAll`** — the plan's 1a: `Check` exports `structsOf` + table-taking readers; `LowerToIr` builds the table once and carries it in `St` | §1.4 + §2.3 rows 1,2,3,5,7,9,10: the table is rebuilt per call, 12 sites in `LowerToIr.elm` over ~2,000 `.field` accesses in `runtime.mid` | algorithmic (kills a whole rebuild) | the bulk of the 81%/15%+substrate |
| **Q2** | **The table build itself is O(n²)+O(n·m)**: `firstRepeat` (`Check.elm:2295`) re-scans with `List.member` per name, `membersOfDecl` (`:2253`) linear-scans every declaration per nested field, and `fieldOffsetIn` (`:2445`) linear-scans a struct's fields per access | §2.3 rows 5,7,9 and the 1.46% `Prelude.member` / 0.59% `cmpStrBytes` | algorithmic | inside Q1's remainder |
| **Q3** | **Do not re-run the check for an unchanged runtime**: `loadArm` checks+lowers `runtime.mid` (`Rt.elm:720-723`) and `lowerAll` runs `programPair` AGAIN (`QbeModule.elm:1841`) — the plan's 1b | one whole RtLang check+lower pass removed per compile | algorithmic (a duplicated pass) | not visible in a SELF ranking; structural |
| **Q4** | `infixTableOf units` hoisted out of the per-unit map (`QbeModule.elm:2755`) — the plan's 1d | cheap, byte-identical | algorithmic | below this profile's resolution |
| **Q5** | The per-allocation term itself (`Rt.gcAlloc` 10% + `conFill`/`con`/`vecStoreYoung`/`allocCons`/`closureFill` ≈ 20%): the #696/#401 seat | §2.3 rows 3,4,6,8 | constant-overhead | ~25%, but Q1 removes a large multiple of it |
| **Q6** | The second inference (`QbeModule.groupSchemes`, the plan's 1c) and the front end | §2.2: parse 1.0%, infer 0.1% on THIS workload — they are NOT the fixed term | algorithmic | ~1%, do not prioritise |

Q1 first, then Q2 (they are the same code), then Q0 (a one-line build change
that may make every later measurement cheaper), then Q3/Q4. Q6 is explicitly
NOT worth the semantic risk on this evidence.

## 4. Q0 measured: `cc -O2` — a NEGATIVE result

The bootstrap link is `cc <emit1.s> -o elmc -lc -lm`, and cc's default is -O0,
so the whole native lane is un-optimised while the node lane runs JIT-compiled.
That looked like free money. It is not:

| build | samples (1 kHz = CPU s) | output |
| --- | --- | --- |
| `cc` (default, -O0), profiled | 569,842 = 569.8 s | 1,730,045 B, sha `b02fcc98…` |
| `cc -O2`, profiled | 609,734 = 609.7 s | 1,730,045 B, **same sha** |

**-O2 is ~7% SLOWER here** (same workload, same host, load 6.7 / 7.0 at start;
self-time distribution essentially unchanged: `Rt.=` 20.94 vs 21.31, `symEq`
11.72 vs 12.35, `gcAlloc` 10.01 vs 9.99). QBE's own register allocator is
already the optimisation; the C compiler's -O2 on QBE's output buys nothing and
the deltas are within this box's run-to-run noise. **Do not spend the build
flag; the runtime's algorithms are the lever.**

## 5. How to reproduce

```sh
# the workload (one source, entry Nested.main) — the fixed term minus the selfhost
printf 'tests/elm-fixtures/nested.elm\n-> /tmp/p/nested.ssa\n' > /tmp/p/manifest.txt

# a. the node lane, with stacks (cumulative):
RUN_STACK_KB=131072 RUN_STACK_KB_DONE=1 node --stack-size=131072 \
  --cpu-prof --cpu-prof-dir=/tmp/p/cpuprof \
  osier-compiler/run.js --batch <the same one-source manifest as JSON>

# b. emit + link the native compiler (prof shim opt-in, exactly like qbe-mk.sh):
jq --arg out /tmp/w/emit1.ssa --arg entry NativeMain.main \
   '.groups[0].output=$out | .groups[0].entry=$entry' \
   osier-compiler/selfhost/manifest.json > /tmp/w/emit.json
RUN_STACK_KB=131072 node osier-compiler/run.js --batch /tmp/w/emit.json
vendor/qbe/qbe /tmp/w/emit1.ssa > /tmp/w/emit1.s
cc -O2 -c tools/qbe/prof.c -o /tmp/w/prof.o
cc /tmp/w/emit1.s /tmp/w/prof.o -o /tmp/w/elmc-prof -lc -lm

# c. the native run, profiled, from the repo root (the corpus is CWD-relative):
AOTRUN_ARGV=1 QBE_HEAP_MB=16384 QBE_ENTRY=Nested.main QBE_PROF_OUT=/tmp/p/n.prof \
  /tmp/w/elmc-prof NativeMain.main --ssa Nested.main /tmp/p/manifest.txt
tools/qbe/prof-report.sh /tmp/w/elmc-prof /tmp/p/n.prof 40
```

Run it ALONE and read `loadavg` before and after: `prof.c` counts CPU time, so a
contended box inflates the wall but not the sample distribution much — and the
distribution is what the queue is ordered by.


