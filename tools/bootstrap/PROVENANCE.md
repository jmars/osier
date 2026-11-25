# The bootstrap seed

`compiler.ssa` — the whole compiler, lowered to ONE QBE IL module — plus
`compiler.ssa.abi`, its ABI marker. Together with the vendored backend and a C
compiler they rebuild the compiler with **no node and no elm**:

```sh
tools/qbe-bootstrap.sh            # from a clean checkout
```

> **THIS SEED IS NOT TRACKED ANY MORE (2026-11-24).** It is a **release-time
> artifact**: a fresh checkout has none, `tools/qbe-bootstrap.sh --freeze`
> writes it locally, and `tools/qbe-bootstrap.sh --verify` establishes the
> fixed point with **no seed at all** (emit₁ → elmc → emit₂ → byte-compare,
> three lines). The paper/artifact freeze commits it deliberately:
>
> ```sh
> tools/qbe-bootstrap.sh --freeze
> tools/qbe-bootstrap.sh --verify          # all three lines green first
> git add -f tools/bootstrap/compiler.ssa tools/bootstrap/compiler.ssa.abi
> ```
>
> Both paths are in `.gitignore`, so the `-f` is the deliberate act. Read the
> rest of this file as the documentation of the RELEASE artifact, not of a
> file that lives in the working tree; the sizes below are provenance of a
> past freeze, and the seed is regenerated at each release.

## What this file is, and what it is not

| | |
|---|---|
| size | 20344145 bytes (19.4 MiB) of PLAIN TEXT |
| sha256 | `d583e0d7be87c021439ef587e0e8da93ac6314b4c1ebec7a47a334e167bad196` |
| runtime.mid | the seed now READS the runtime surface text at run time instead of baking it: `osier-compiler/runtime.mid`, sha256 `47a4e17b1df38342269f4d5403ab7234574d2a27560b8a25b23ccb2ac8d1f665` (the moved home of `Mid/RtSource.elm`'s `source` blob, byte-identical after the `//` header comment). A seed-built compiler EMITS depending on this file — the fixed point now spans **seed + runtime.mid + rt.o** |
| provenance | MEASURED: emitted once by the stock (elm+node) compiler, from the selfhost manifest `osier-compiler/selfhost/manifest.json` (sha256 `50168c9ca87cd056ad6d8cb1d1fddf03645d72ccac7940f2fcc218afa5362540`), entry `NativeMain.main`. RE-FROZEN at stage-6 A5 (the driver flip: `QBE_MIDDRIVER` default ON), then at M1 (the runtime-surface move: `Mid/RtSource.elm` deleted, the text lives in `osier-compiler/runtime.mid` and is read by both drivers), then at stage-6 B0 (the frame machinery retarget), then at stage-6 B1 (the apply-family retarget: `Rt.frame-enter`/`Rt.frame-leave` as Mid rawAbi defuns, the prologue/return retarget behind `QBE_MIDDRIVER` — 125/159 corpus artifacts and the selfhost emit moved), then at stage-6 B0perf (the frame-zero slot loop: `Rt.frameZero` zeroes a full 40-byte slot per iteration with a header-held raw counter — the 175x fix), then at stage-6 B0perf-2 (the frame-zero WORD loop: `Rt.frameZero` is now a rawAbi `word -> word` defun whose `recur` is an in-frame word self-tail — no `:val` on the path, the 3.4x->~1.6x close; `lowerTailWord` gains the word-If join and word self-tail arms), then at stage-6 B1fix (the copyWords WORD loop: `Rt.copyWords`/`Rt.copyWordsGo` are rawAbi word defuns — no `:val` on the copy path — plus the rtApply ret-class DERIVATION from `rawAbiRetClass` and the `.tail` no-collect invariant comments), then at stage-6 B2 (the tail/bounce retarget: `Rt.tail-known`/`Rt.bounce`/`Rt.bounceGo` join the Mid surface — the static-buffer staging + the rawAbi bounce trampoline, and `rawsym("rt_bounce")` re-points to `q_Rt_x2ebounce` in both Mid dispatch sites), then at stage-6 B2fix (the per-call `malloc(80)` `Ret` LEAK fix: a libc `free` after the `Blit` in Lower's Agg-ret `@ret` block — ONE site covers all three arms (`Rt.apply-tail` ×2, `Rt.tail-known`); 125/159 corpus artifacts moved again, the same 34 `compile_error` groups byte-identical), then at stage-6 P1a (the apply-family per-call malloc LEAK fix: libc `free`s for the 32-byte `state` block in `Rt.apply`/`Rt.apply-tail` and the 640-byte `buf` + 32-byte `disp` pair in the saturated/over-applied arms of `Rt.applyGo`/`Rt.applyTailGo` — ~704 B leaked per saturated closure call, ~3.5 GB peak RSS over the 5e6-iter applyperf chain pre-fix, ~6 MB post-fix; 125/159 corpus artifacts moved again, the same 34 `compile_error` groups byte-identical; the hatch-OFF attribution window vs the pre-A5 baseline `f55bf1b^` still holds 159/159), then at stage-6 P1b (the apply-family field-projection BLIT fix: `RawPayload`/`RawPayload32`/`RawTagOf`/`RawTagIs` read a slot-resident binder's word straight out of its OWN slot instead of `lowerVal`-blitting the 40-byte Value into a fresh slot first — gated on `QBE_MIDDRIVER` so the hatch-OFF window stays byte-identical; 125/159 corpus artifacts moved again, the same 34 `compile_error` groups byte-identical; the seed shrank 20,635,962 -> 20,249,444 B as the compiler's own emit lost the redundant blits), then at stage-6 P1c (the WORD-CONDITIONAL `if`: a bare word 0/1 condition branches with a direct `jnz` — no `mkbool` box, no frame slot, no reload; the `:val` boxed spelling stays byte-identical; the frame enter/leave path — `Rt.frameZero`, `Rt.frameBlock`, `Rt.frame-leave` plus `Rt.copyWordsGo` — converts to the word form; a word-VALUED `?:`/block-if join as a condition is a LOUD J1 reject, never a silent box-and-misread; 125/159 corpus artifacts moved again, the same 34 `compile_error` groups byte-identical; the seed grew 20,249,444 -> 20,304,087 B; the hatch-OFF attribution window vs `f55bf1b^` still holds 159/159) — see below, then at the P1c FIX (the two word-cond shapes that cannot lower to `jnz <temp>` — a bare word literal and a bare word variable, both now LOUD J1 rejects; a CHECKER-only change, so the emit moved only because the checker's own code is part of this compiler: `runtime.mid` sha256 is UNCHANGED, which is the proof that no emitted construct moved), then at stage-6 P1d (the apply family's own boxed conditions convert to the word form — `Rt.applyGo`/`Rt.applyTailGo`'s `tagis(f,6)==0`/`rem==nargs`/`rem>nargs` as bare word compares, the `napp>0 && env==0` check nested into two word `if`s, the `envlen>napp`/`capslen>0` `?:`s unwrapped — and the 640-byte buf staging dies: a new `rt_call2r(code, caps, napp, args, nargs)` bridge (Lower.elm, gated on `s.midDriver`) computes the callee's param pointers with branchless selects and passes the free-var captures as the callee's env, so the saturated/over-applied arms call it directly with no `malloc(640)`, no `malloc(32)` disp, no two `copyWords` staging loops; apply-perf 3.6x -> 1.6x; 125/159 corpus artifacts moved again, the same 34 `compile_error` groups byte-identical; the seed grew 20,309,691 -> 20,387,138 B; the hatch-OFF attribution window vs `f55bf1b^` still holds 159/159); then at B4 (the shrink: `tools/qbe/hostshim.zig` -> `hostshim.zig`, the Zig seats deleted, the `QBE_MIDDRIVER` hatch CLOSED — the corpus is BYTE-IDENTICAL 159/159 with NO re-freeze; the ABI MARKER MOVED because `rt:exports` shrank from 44 to 31 exports; the seed grew 20,387,138 -> 20,344,145 B) |
| the exact emit | `tools/qbe-bootstrap.sh --freeze` (it is `node osier-compiler/run.js --batch <manifest with output=this file>`; `tools/qbe/qbe-selfhost.sh` step 1 is the same emit) |
| compiler.js mode | DEV — `elm make` **without** `--optimize`, the mode `tools/osier-numbers.sh` builds. NOT verified for an `--optimize` build; re-freezing under release mode could land different bytes |
| what it contains | the compiler's whole middle tier: parser, type checker, Mid, and the QBE backend itself (`Mid/Qbe/{Il,Lower,Peephole,Print}`, `Mid/QbeModule`) — 4,015 functions, 830,180 lines |

It is a **fixed point**: the compiler this file builds (given
`osier-compiler/runtime.mid`, the `rt.o` it links) re-emits this file, byte for
byte.

```
MEASURED (shared host, so wall clock varies).  ONLY the first row was re-measured
at the B1fix re-freeze (HEAD `08d48f8` + the uncommitted B1fix work — stage-6
B1fix, the copyWords word loop + ret-class derivation); the
three native rows are the 2026-10-10 measurement at HEAD `53f19b6` and have NOT
been re-run (`--verify` is a ~742 s native emit, deliberately kept out of the
loop), so their sizes are that HEAD's, not today's.
  emit (stock, node)          16.2 s  20,635,687 B  compiler.ssa   <- this file
  vendor/qbe/qbe compiler.ssa 18.5 s  40,288,789 B  compiler.s            [53f19b6]
  cc compiler.s rt.o           3.2 s  14,629,880 B  the native compiler   [53f19b6]
  that compiler --ssa (QBE_HEAP_MB=8192)
                             733.0 s  12,597,185 B  == this file, byte for byte  [53f19b6]
```

**RE-MEASURED at the 816078f checkpoint (2026-11-24), the first time the
elmc-via-`--verify` fixed point was ever run** — `tools/qbe-bootstrap.sh
--verify` on `main @ 816078f` + the seed-untracking unit's tree, exit 0, its
three lines green (`emit: OK 63884936 B`, `abi: sane`, `fixpoint: EXACT
63884936 B`):

```
  emit₁ (stock, node)        212.3 s  63,884,936 B  == the seed on disk, byte for byte
  vendor/qbe/qbe emit₁        36.0 s  69,877,625 B  .s -> cc -> elmc (17,402,776 B)
  elmc --ssa (QBE_HEAP_MB=32768)
                            3616.2 s  63,884,936 B  == emit₁, byte for byte
```

The fixed point is EXACT through the native driver, and the cost has followed
the module: ~5x the bytes of the 53f19b6 row, ~5x the wall clock. That is why
`--verify` is a release/checkpoint instrument and not a per-landing gate.

(The native re-emit's heap is the one knob with a real bill attached: at
`QBE_HEAP_MB=8192` the run peaked at **8.55 GiB RSS**; the GC was told to
reserve 128 GiB, was refused, mapped 64 GiB instead, and grew the heap to
whatever the live set needed. Too small a heap is a loud `heap exhausted`
panic, never a wrong answer.)

## Text, not compressed — deliberately

The whole value of this seed is that **two binaries the tree already vendors**
(`vendor/qbe/qbe`, built by `cc`+`make`; and `cc` itself) turn it into a
compiler. Compressing it would save ~11 MiB and put a decompressor — some third
tool, in *some* revision — between a clean checkout and a compiler. That is the
property, traded for a rounding error of disk. The file is committed as emitted.

The cost is real and is not hidden: **12.6 MB of text in git**, and it will
drift as sources change (see *Staleness* below).

## The ABI marker — the actual hazard this guards

`compiler.ssa` is not self-contained. It CALLS the runtime's exported symbols
(`rt_string`, `rt_con`, `rt_vec_alloc`, `rt_root_push_value_array`, `rt_boot`, …), DECLARES its own
view of three aggregates

```
type :val  = align 8 { w, l, l, l, l }        (the runtime's Value, 40 B)
type :ret  = align 8 { :val, w, l, l, l, w }  (the runtime's Ret,   80 B)
type :desc = align 8 { l, w, w }              (the Desc PREFIX, 16 B; the
                                              descriptor OBJECT is 24 B — the
                                              emitted data carries one more
                                              word, the global-closure cache)
```

and DEFINES the arity table (`export function :ret $rt_call0..$rt_call16`) that
`rt.o` dispatches into through `Desc.code`. **Nothing in that pairing is checked
by QBE or by `cc`.** A `.ssa` and an `rt.o` built from different revisions of
the runtime link cleanly and then read each other's structs at the wrong
offsets — a silent wrong answer, this repo's stale-artifact class, and the
reason `tools/qbe/qbe-mk.sh` carries a freshness probe at all.

`tools/qbe/abi-fingerprint.sh` derives a marker from the *declarations* of that
interface (comments and whitespace stripped, so a comment edit does not move
it):

| component | source |
|---|---|
| `rt:exports` | every `export fn` signature in `tools/qbe/hostshim.zig`, sorted |
| `rt:callN` | every `extern fn rt_callN` signature in `tools/qbe/hostshim.zig`, sorted |
| `rt:types` | `max_arity`, `Desc`, `Meta`, `Ret` in `tools/qbe/hostshim.zig` |
| `gc:layout` | the LAYOUT CENSUS: the digest of `osier-compiler/src/Mid/RtLayout.elm`, the single definition of every cross-ABI number (`tools/qbe/layout-census.sh --marker`). `types.zig` and `rt.zig` are checked *against* it — see below |

`tools/qbe-bootstrap.sh` recomputes it before it builds anything and **refuses**
on a mismatch, naming the component that moved. To watch the guard fire, see
*Proving the guard fires* below.

**What the marker does NOT cover, and what covers it instead:**

- ~~*The seed's own mirror of the layout.*~~ **CLOSED by the layout census
  (handoff-osier-zigretire-plan STAGE 2).** The emitted `:val`/`:ret`/`:desc`
  are no longer a mirror: `Mid.Qbe.Il` DERIVES them from `Mid.RtLayout`, which
  is also what `gc:layout` digests, so an `Il` that disagreed with the runtime
  would disagree with `RtLayout` and the marker would move. The remaining
  half — the seed *bytes* being a fixed point — is still the `--verify` /
  `qbe-selfhost.sh` oracle.
- *Missing symbols.* The linker already refuses an undefined reference —
  including a `rt_callN` the seed fails to define, because `tools/qbe/hostshim.zig` externs all
  of them. An explicit symbol cross-check would be redundant with `cc`, so
  instead `tools/qbe-bootstrap.sh` asserts the one thing a reader wants in one
  place: `nm` on the linked compiler shows exactly as many `rt_callN` symbols
  as `tools/qbe/hostshim.zig` externs (17). A *truncated* arity table dies loudly at runtime
  through `callArityRet` ("arity exceeds the qbe rt_callN table"), not
  silently — but the count check makes it visible before the first run.
- *Prim name strings.* The generic `rt_prim` entry is DELETED at B4; the
  `rt_prim_*` direct wrappers (one per prim-table row) are the live route.  A
  name/table mismatch on a KEPT row is caught by the primdirect-symbols row in
  `tools/qbe/qbe-check.sh`, not silently.

### Proving the guard fires

```sh
# in a scratch COPY of the tree, perturb the runtime interface:
cp -r . /tmp/guardprobe && cd /tmp/guardprobe
sed -i 's/^const max_arity: i32 = 16;/const max_arity: i32 = 17;/' tools/qbe/hostshim.zig
tools/qbe-bootstrap.sh --check      # exit 1, naming rt:types
```

A guard that cannot be shown to fire is not delivered; this one is shown in the
task record.

## Staleness: REPORT-ONLY, never a gate

The seed is a *seed*, not a currency. It will drift: any change to a manifest
source, to the fixed corpus, or to `run.js` means the tree would no longer emit
these exact bytes. That is expected and acceptable — a stale seed still
bootstraps, and the compiler it builds compiles the **current** sources.

So staleness is reported and nothing more:

```
tools/qbe-bootstrap.sh --status          # FRESH | STALE (exact emit+cmp) | ABI-STALE
```

and `tools/osier-numbers.sh` prints the same as its `seed status:` line
(step 2c, report-only, never a failure). **Do not turn this into a gate.** The
load-bearing correctness oracle is the `.ssa` fixed point plus the test suites;
a check that a legitimate source change breaks is a check that generates
re-freeze rituals, and this project has paid for those twice.

Since 2026-10-12 the `STALE` verdict is the **exact check**: `--status` emits
the current manifest (the same work `--freeze` does minus the write) and
`cmp`s the result against the committed seed.  The previous status hashed the
manifest INPUTS — a proxy that reported FRESH for four units while the emit
had been impossible since stage 4 (a missing manifest source made `--freeze`
die with `unknown name: gcProgram`).  Hashing inputs cannot see an emit that
fails or produces different bytes; only running the emit can.  The cheap ABI
marker (`abi-fingerprint.sh --status`) is kept as a second, cheaper signal —
it is not wrong, it is just insufficient.

## Regeneration — one command, both halves together

```sh
tools/qbe-bootstrap.sh --freeze
```

It re-emits the seed from the **current** `osier-compiler/selfhost/manifest.json`
with the stock compiler (this is the only path in the bootstrap tooling that
runs node) and re-freezes the marker from the resulting bytes. The seed and its
marker must move together: a re-frozen marker with an old seed is exactly the
silent mismatch the marker exists to prevent.
