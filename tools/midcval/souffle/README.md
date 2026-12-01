# tools/midcval/souffle — the Datalog (Soufflé) phase, PILOT

The verification arc's step 2 (`docs`/`VAL-REMOVAL.md`, "The verification arc"):
a static check that runs in **seconds over the emitted IL** instead of a
recompile-the-world gate.  This directory is the pilot: ONE analysis, over ONE
fact schema, wired as an **optional stage** — nothing in
`tests/elm-fixtures/run-elm-gate.sh` calls it, and the Lean validator's own
invariants (R1/R2/R3/R5/R6/R7) are untouched.

    lean/Midcval/Facts.lean              the exporter: .ssa -> Soufflé relations
    tools/midcval/souffle/safepoint.dl   the analysis: the U-P3 slot-coverage contract
    tools/midcval/souffle/check.sh       the runner: facts -> souffle -> the report contract
    tools/midcval/souffle/gate.sh        the ONE gate: the two-sided acceptance assertion
    tools/midcval/souffle/fixtures/      the pre-fix / current acceptance pair

## The contract it checks

`Mid/Qbe/Lower.elm`'s U-P3 "live-zero" pass gives every framed defun a scanned
PREFIX: the header's live word `L` says slots `0 .. L-1` are scanned by the
collector and every slot above it is not.  Before every `Call` — the pass's own
conservative safepoint set is **every** call, not only the allocating ones — the
emit must therefore show `L` **above every slot that definitely holds a written
word**.  A written word outside the prefix is a word the scavenge never
relocates: the stale root that killed `Vecfill.fill 1000000` at N≈124k on the
4-byte arm.

The pass computes `L` from its own must-analysis of the frame's writes
(`fullSlotWrite`).  This analysis recomputes that must-analysis **from the
text**, so a disagreement is the pass's blindness, named per
`(defun, block, instruction, slot)`.

**The defect it was built to catch.**  At `valSizeBytes == 4` a Value slot is
written with `storew`, and the pre-`3d75abd` `fullSlotWrite` recognised only
`StoreL`/`StoreD`/`Blit` — so 5,759 of vecfill's 5,802 value-slot writes were
invisible to it (`git show 3d75abd`), `L` stayed at the prologue's blits, and
every young block named by a BODY slot went un-relocated.

## The fact schema

`midcval --facts <dir>` (the same parser, `Ssa.lean`, the invariants read)
writes one tab-separated `.facts` file per relation:

| relation | columns | meaning |
| --- | --- | --- |
| `instr` | `f b pc op dst o1 o2` | one row per instruction, **plus the block terminator** at `pc = len(body)` with `op` = `jmp`/`jnz`/`ret`/`hlt`/`fall` (a `fall` row carries the next block's label in `o1`), so the CFG is derivable from `instr` alone |
| `slot_write` | `f b pc slot clr temp` | one row per frame slot the store/blit's WIDTH covers; `clr`=1 when the stored word is the constant 0, `temp` is the stored temp (`""` for a constant) |
| `call_may_collect` | `f b pc callee` | every `call` — NOT `tcall` (the frame is unlinked before the jump, and the pass does not treat it as a site) |
| `heap_derived` | `f t` | a temp that MAY hold a tagged heap pointer: call and load results, closed through the copies/arithmetic — a ROW ANNOTATION, never a filter |
| `live_bump` | `f b pc lvl` | `storel <lvl>, %lp`, the header's live word as the text states it |

`live_bump` is the one relation the pilot brief's four do not name: the header's
live word is not one of the frame's value slots, and folding it into
`slot_write` would make one row mean two things.

## Running it

    install Soufflé (below)
    cd lean && lake build midcval             # the exporter lives in the validator
    tools/midcval/souffle/check.sh <file.ssa | dir-of-ssa> [...]

The last line is the validator's own report contract, so the existing harness
reads it unchanged:

    R1 <defun> @<block> [<pc>]: slot <k> outside the live prefix (<l>) [value|word]
    R1 <count>
    PASS | FAIL <n> | REFUSED <reason>

Exit 0 PASS, 1 rows, 2 REFUSED or a harness failure.  A NON-IL artifact (the
gate's `err …` payloads) is tallied and skipped, as `run-corpus.sh` does.  Env:
`MIDCVAL_BIN`, `SOUFFLE_BIN`, `SOUFFLE_LIB`, `SOUFFLE_JOBS` (souffle threads per
artifact, default 4), `CHECK_JOBS` (artifacts in flight, default 8),
`SOUFFLE_KEEP_DIR` (keep each artifact's `report.csv`).

## Installing Soufflé (Arch, MEASURED 2026-12-01)

There is no Arch package (`pacman -Ss souffle` = 0 hits), so the published Linux
build is used as a self-contained tree under `/opt/souffle` — nothing in this
repository, nothing under `osier-compiler/`:

    cd /tmp && mkdir sfi && cd sfi
    curl -sL -o s.deb \
      https://github.com/souffle-lang/souffle/releases/download/2.5/x86_64-ubuntu-2404-souffle-2.5-Linux.deb
    mkdir x && bsdtar xf s.deb -C x && tar xzf x/data.tar.gz -C x
    mkdir -p /opt/souffle/bin /opt/souffle/include /opt/souffle/lib
    cp -a x/usr/bin/* /opt/souffle/bin/
    cp -a x/usr/include/souffle /opt/souffle/include/
    # the distro's NARROW ncurses sonames, which Arch does not ship
    curl -sO https://deb.debian.org/debian/pool/main/n/ncurses/libncurses6_6.6+20260608-2_amd64.deb
    curl -sO https://deb.debian.org/debian/pool/main/n/ncurses/libtinfo6_6.6+20260608-2_amd64.deb
    for d in libncurses6_*.deb libtinfo6_*.deb; do
      n=$(basename "$d" .deb); mkdir -p nc/$n; bsdtar xf "$d" -C nc/$n
      tar xzf nc/$n/data.tar.gz -C nc/$n; done
    cp -P nc/*/usr/lib/x86_64-linux-gnu/libncurses.so.6* \
          nc/*/usr/lib/x86_64-linux-gnu/libtinfo.so.6* /opt/souffle/lib/
    LD_LIBRARY_PATH=/opt/souffle/lib /opt/souffle/bin/souffle --version

`check.sh` sets `LD_LIBRARY_PATH=/opt/souffle/lib` itself, so no shell profile is
needed.  Two facts a re-install will want: a SYMLINK of Arch's `libncursesw.so.6`
onto `libncurses.so.6` does **not** work (`version 'NCURSES6_5.0.19991023' not
found` — the wide and narrow libraries carry different version nodes), and
`-c` (compiled mode) does not work on this box (it links
`/usr/lib/x86_64-linux-gnu/lib{sqlite3,z,ncurses}.so`), which is why the
interpreter with `-j` is what the runner uses.

## The gate

    tools/midcval/souffle/gate.sh                       # the committed pair, ~0.2 s
    CORPUS_CUR=<cur-dir> CORPUS_PRE=<prefix-dir> \
      tools/midcval/souffle/gate.sh                     # + the corpus pair, minutes

Two-sided, and it is the SAME analysis on both sides: CURRENT must PASS with 0
rows, PRE-FIX must FAIL with at least one.  `CORPUS_CUR`/`CORPUS_PRE` add the
same two assertions at corpus scale, where the emit dirs are

    QBE_WORDWIDTH=32 MIDCVAL_KEEP_DIR=<dir> \
      tools/midcval/run-corpus.sh --emit-only --no-baseline

in the current tree and in a `git worktree` cut at `3d75abd^` (`build.sh` there
builds the pre-fix `compiler.js` in 11 s).  The 4-byte arm is not optional: the
pass is blind only where `valBytes == 4`, so the 8-byte emit passes on both
sides and proves nothing.

## MEASURED (2026-12-01, this unit)

`Vecfill.fill` emitted at `QBE_WORDWIDTH=32`, 2.1 MB, 388 defuns:

| emit | rows | of which `value` | verdict |
| --- | --- | --- | --- |
| CURRENT tree (main @ 77e5312) | **0** | 0 | `PASS` |
| PRE-FIX (`git worktree` at `3d75abd^`, rebuilt) | **2,451** | 2,003 | `FAIL 2451` |

Per-artifact cost on that artifact: `midcval --facts` 0.4 s, `souffle -j4`
5.0 s (18 s single-threaded, 2.1 s at `-j16`), whole `check.sh` 5.4 s.

**The whole corpus**, emitted at `QBE_WORDWIDTH=32` (196 groups, 96 s per emit,
129 IL artifacts and 67 `err` payloads on the current tree / 127 + 69 on the
pre-fix tree):

| corpus emit | rows | of which `value` | verdict | wall |
| --- | --- | --- | --- | --- |
| CURRENT (main @ 77e5312) | **0** | 0 | `PASS` | 2 m 15 s |
| PRE-FIX (`3d75abd^`) | **305,153** | 262,429 | `FAIL 305153` over 470 defuns | 2 m 22 s |

at `CHECK_JOBS=8 SOUFFLE_JOBS=4` on a 32-core box (≈60 min of CPU for the
pre-fix side).  So: seconds per artifact, a couple of minutes per corpus — NOT
the "seconds over the corpus" the arc's step 5 projects, and the per-artifact
`souffle` process is the reason (see "What this is not").

The committed acceptance pair is `fixtures/storew-blind-w32-prefix.ssa` (FAIL 9)
and `fixtures/storew-blind-w32-current.ssa` (PASS), each 2–4 KB: they are the
defuns `$q_Rt_x2eallocSym` and `$q_Prelude_x2eJust` **plus the emit's own
`type :val` line**, cut with

    head -2 <emit>.ssa
    awk -v d=q_Rt_x2eallocSym 'BEGIN{p=0} $0 ~ "^function .*\\$"d"\\(" {p=1} p{print} p&&/^}$/{p=0}'

The check is per-defun, so the cut preserves exactly what it asserts; the full
2.1 MB artifacts stay out of the tree and are regenerable from the two commits.

## What this is not

- **Not a proof.**  Same wording guard as `tools/midcval/README.md`: a GC-safe
  miscompile passes.  It says nothing about value origin — that stays R1/R1b in
  `Checks.lean` — and nothing about mid-c source, which it never reads.
- **Not a replacement for the Lean invariants yet.**  The migration is
  opportunistic (arc step 3): a query moves here when a NEW query is needed.
- **Not a gate dependency.**  `check.sh` is the optional stage; the gate's
  phases are unchanged.
- **Not fast on a whole corpus yet**: one artifact is seconds, but the
  per-artifact `souffle` process is the ceiling.  A single aggregated fact set
  (one id column per artifact, one `souffle` process) is the obvious next step
  and is NOT done here.
