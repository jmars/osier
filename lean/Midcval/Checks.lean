/-
midcval — Checks: R1 (rooted), R2 (scan-safe), R5 (frame geometry), R6
(enter/leave balance).

SCOPE.  Four decidable checks over the parsed text, each returning
`Violation`s with the plan's locator (defun, block, instruction index, the
temp/slot/constant).

R1 ROOTED, split into the two facts the emit's discipline actually states
(Lower.elm:15566-15585 + docs/qbe-backend.md:137-150):

  R1a  no HEAP-DERIVED temp is live across a call that may collect.  A QBE
       register holding a pre-call pointer is stale after a scavenge even when
       the same value also sits in a scanned slot — the collector updates the
       SLOT, not the register.  This is the class docs/qbe-backend.md:139-141
       names (QBE promoting a slot store+reload into a callee-saved register).
       A site counts only if it is ALSO in the REACHING-DEFINITIONS set at the
       call: backward may-liveness propagates a site along every predecessor
       edge, so without the intersection a site defined in ONE arm of a diamond
       is "live" across a call in the other arm — where it cannot be in the
       register (unit 2 MEASURED that as R1a's zero-delta cause, unit 3 fixes
       it; `fixtures/diamond-rd.ssa` pins it).
       WHAT R1a MEANS SINCE THE USE-SHAPE PASS (unit 7, its fix round, and
       units 8–9): no heap-derived temp that the program ever READS AS A
       POINTER is live across a collecting call.  A word the defun only
       compares, branches on, passes as `w`, stores narrowly, or copies
       (`or x, 0`, `and x, -1`, `or %v, %z`) and never follows is not
       reported; a word it does follow — a `load`/`store`/`blit` address, an
       `l`/`env` argument, an indirect call target, a `storel`/`stored`, a
       `ret`, a tag idiom (`and x, 7`, `or x, 1`, `sub x, 1`) and any op
       outside the integer vocabulary — keeps its row, among others, and the
       derivation is closed BACKWARD through the copies and temp-on-temp
       derivations of a bin op (`Origin.lean` §5).  The derivation edges are
       scoped to a WORD-class (`=l`) result: a `=d` (float64) or `=w` (32-bit)
       bin result is not a pointer, so nothing is derived through it (a direct
       use of that result still blocks it); `add`/`sub` stay unscoped for
       every class.
  R1b  every HEAP-DERIVED slot whose content is live across a call that may
       collect has index < the `live` word stored before that call.

Both are keyed by DEFINITION SITE (unit 2, plan §3 S1): a message says
`%t5#2`, the third definition of `%t5`, so a row names the value it means even
where the emitter reuses a temp name in two arms of a diamond.

R2 SCAN-SAFE.  At a call that may collect, every slot `k < live` holds a word
the collector's scan reads correctly (`Abi.isScanSafe`): a genuine heap pointer
(tag 1 is the tag it follows), or a word whose possible low-three-bit tags are
neither 1 (follow) nor 7 (poison).  The word's tag set comes from
`Origin.tagSetOp`'s reference model of `runtime.mid:6994-7003`; the message
carries the mask and names the tag.

UNIT 4: the fact R2 tests is the one AT THE CALL.  It used to be the defun-wide
join of every store to the slot (`Origins.slot`), masked with the window — so a
row meant "unsafe SOMEWHERE in the defun AND in the window at SOME call", two
facts that need not coincide (ledger #370 measured a row of exactly that shape
whose slot was overwritten before every collecting call).  `Flow` is the
forward dataflow that says what the slot holds at THIS point; the defun-wide
facts stay for R1b and R3, which read `Origins.slot`/`Origins.site` unchanged.
A `loadl` COPIES a word, so the flow records that word's fact at the LOAD
(`Flow`'s `St.temps`) and a store of the loaded temp reads it THERE — never the
source slot at the store, which a clear in between would narrow.

R5 FRAME GEOMETRY.  Every slot ADDRESS an instruction uses satisfies
`k < nslots`, with the index read from the temp's DEFINING instruction (never
from its name — the emitter gives derived addresses fresh counter names); every
`live` bump is `0 ≤ N ≤ nslots`; `%lp = %f - 24` exactly.

R6 ENTER/LEAVE BALANCE.  Every path from the LINK store (`storel %lp, %fg`) to
an exit (`ret`/`tcall`/`hlt`) passes the UNLINK (`storel %fp, %fg`) — the shape
`Lower.elm` splits at `frameExitInsts` and splices at EVERY exit site.  The
check is post-dominance (`Cfg.pdom`): an exit block is balanced iff every path
from it passes the unlink's block, and inside the unlink's own block iff the
exit's instruction comes after the unlink.  A block whose body DIES (a call to
`Rt.die`/`exit`, which never returns) is exempt — `Lower.elm:15745-15750` says
so explicitly ("`Rt.die`/`Rt.halt` are exempt (they never return)"), and the
emitter relies on it: every `@pbad` arm is `storel N, %lp` / `call Rt.die` /
`hlt` with no unlink.

STATUS.  The `live` word is tracked by a small constant-propagation fixpoint
over blocks, SEEDED with the ABI's enter-time 0 and propagated across block
edges (see `liveEntry` for the seed and for why R1b and R2 read opposite ends of
a predecessor disagreement).  R1/R2 are checked on `native` frames only; R3
(Safepoints) covers the frame-free arms.

`tcall` SITES ARE NOT CHECKED HERE.  `checkR1R2` matches `.call` only, so a
`tcall` safepoint (MEASURED: 5,766 in the seed) skips R1/R2.  That is safe on
THIS emitter only because the frame is UNLINKED before a tcall, so the caller's
slots are out of the chain while the callee runs: MEASURED, 5,758 of the 5,766
are immediately preceded by `%fp =l loadl %fna` / `storel %fp, %fg`, and the
other 8 are in defuns whose frame is not native at all (`apply_tail`,
`applyTailGo` are ZERO-BUMP — `alloc8` with no `%lp`/link — and `rt_call2r` has
no `%f`).  The unlink is an R6 property (enter/leave balance) and `checkR6`
below CHECKS it: a tcall whose defun does not pass the unlink first is an R6
row.  So this exemption is backed by a check rather than stated as a
dependency — but it is the R6 property that is checked, not the tcall's own
R1/R2 obligation, which remains unexamined.
-/

import Std
import Midcval.Cfg
import Midcval.Flow
import Midcval.Liveness
import Midcval.Origin
import Midcval.Safepoints

namespace Midcval

/-! ## The `live` word's value -/

/-- The `live` value a bump instruction writes, if it is a bump. -/
def bumpValue (c : Ctx) (i : Inst) : Option Nat :=
  match i with
  | .store "storel" (.con n) (.tmp t) =>
    if t == "lp" && n >= 0 then some n.toNat else none
  | _ => none

/-- Walk one block from a starting `live` value; return the value BEFORE each
instruction (`[i]`), and the exit value. -/
def liveWalk (c : Ctx) (b : Nat) (entry : Option Nat) : Array (Option Nat) × Option Nat :=
  Id.run do
    let body := (c.f.blocks.getD b Cfg.emptyBlock).body
    let mut out : Array (Option Nat) := #[]
    let mut cur := entry
    for i in [0:body.size] do
      out := out.push cur
      match bumpValue c (body.getD i (.cmt "")) with
      | some n => cur := some n
      | none => pure ()
    return (out, cur)

/-- The `live` value at each block's entry, as a pair of arrays
`(smallest, largest)` over the paths that reach the block.  `none` = no path has
delivered a value yet.

THE SEED.  `live` starts at 0 at enter (the prologue's `storel 0, %lp`, the
frame header in `Abi.lean`), and the ENTRY block has no predecessor to deliver
that value, so it is seeded here.  Without the seed no block is ever known,
nothing crosses a block boundary, and every call site whose covering bump sits
in an earlier block reads `live = 0` — which makes R2's window
`((1 <<< 0) - 1)` EMPTY (it cannot contain a violation) and makes R1b report
every live val slot with "live = 0".  MEASURED before this fix: 921/921 seed
R1b rows said "live = 0", and `scan-unsafe.ssa` with its bump moved one block
earlier PASSed.

THE TWO DIRECTIONS.  Predecessors may disagree, and the two checks need
OPPOSITE ends of the disagreement:

  * R2 scans the slots `k < live`, so the widest window ANY path can scan is the
    MAXIMUM of the predecessors' exits.  Choosing a narrower value cannot
    contain a violation — that is the unsound direction the old "disagree →
    unknown → 0" rule took.
  * R1b asserts that a live val slot's index is < `live`, i.e. that the bump
    covers it on EVERY path, so it needs the MINIMUM.  Reporting against the
    maximum would hide a slot that a narrower path does not cover.

Both ride one fixpoint: the maximum only grows and the minimum only shrinks, so
the iteration is monotone and the fuel bound is never the thing that decides. -/
def liveEntry (c : Ctx) : Array (Option Nat) × Array (Option Nat) :=
  Id.run do
    let n := c.f.blocks.size
    let mut lo : Array (Option Nat) := #[]
    let mut hi : Array (Option Nat) := #[]
    for _ in [0:n] do
      lo := lo.push none
      hi := hi.push none
    -- the seed: `live = 0` at enter, for the block that has no predecessor
    if n > 0 then
      lo := lo.set! 0 (some 0)
      hi := hi.set! 0 (some 0)
    let mut fuel := 4 * n + 16
    let mut changed := true
    while changed && fuel > 0 do
      changed := false
      fuel := fuel - 1
      -- each block's exit values, once per round
      let mut exitsLo : Array (Option Nat) := #[]
      let mut exitsHi : Array (Option Nat) := #[]
      for b in [0:n] do
        let eHi := hi.getD b none
        let xHi := (liveWalk c b eHi).2
        exitsHi := exitsHi.push xHi
        -- the two walks are the same one wherever no predecessor has disagreed,
        -- so the second is only paid where it can differ (the fixpoint runs on
        -- every block of a 68 MB artifact; two walks per block per round is a
        -- 2x on the whole analysis)
        exitsLo := exitsLo.push (if lo.getD b none == eHi then xHi else (liveWalk c b (lo.getD b none)).2)
      for b in [0:n] do
        let mut newLo := lo.getD b none
        let mut newHi := hi.getD b none
        -- a block is known as soon as ANY predecessor has a computed exit
        for p in (c.cfg.preds.getD b #[]) do
          if p < n then
            match exitsLo.getD p none with
            | some pl => newLo := some (match newLo with | some x => min x pl | none => pl)
            | none => pure ()
            match exitsHi.getD p none with
            | some ph => newHi := some (match newHi with | some x => max x ph | none => ph)
            | none => pure ()
        if newLo != lo.getD b none || newHi != hi.getD b none then
          lo := lo.set! b newLo
          hi := hi.set! b newHi
          changed := true
    return (lo, hi)

/-! ## R5 -/

/-- The temps an instruction reads or writes THROUGH: a load's address, a
store's address, both halves of a blit, and every argument a call receives.
These are the only places a slot ADDRESS is used; a derived address that is
computed and never used as one is not a frame-geometry fact. -/
def addrTemps : Inst → List String
  | .load _ _ _ a => a.temp?.toList
  | .store _ _ addr => addr.temp?.toList
  | .blit src dst _ => src.temp?.toList ++ dst.temp?.toList
  | .call _ _ _ args => args.flatMap CallArg.temps
  | .tcall _ _ args => args.flatMap CallArg.temps
  | _ => []

/-- The byte width each addressed temp is accessed WITH: a load's own width, a
store's, a blit's byte count, and ONE WORD (`Layout.slotStride`) for a call's
slot-addressed argument.  R5's span bound reads this — the address's slot index
alone cannot say how far the access reaches. -/
def addrAccesses (l : Layout) (ins : Inst) : List (String × Nat) :=
  match ins with
  | .load _ _ op a => (a.temp?.toList).map (fun t => (t, loadWidth op))
  | .store op _ a => (a.temp?.toList).map (fun t => (t, storeWidth op))
  | .blit src dst n => (src.temp?.toList ++ dst.temp?.toList).map (fun t => (t, n.toNat))
  | .call _ _ _ args => (args.flatMap CallArg.temps).map (fun t => (t, l.slotStride))
  | .tcall _ _ args => (args.flatMap CallArg.temps).map (fun t => (t, l.slotStride))
  | _ => []

/-- R5: every slot ADDRESS a defun USES satisfies `k < nslots` AND the access's
own WIDTH stays inside the block, every `live` bump is `0 ≤ N ≤ nslots`, and
`%lp = %f - 24` exactly.

THE SLOT INDEX COMES FROM THE DEFINING INSTRUCTION, NEVER FROM THE NAME.  The
emitter gives a derived-address temp a fresh counter name, so a name that looks
like `%s<k>_<j>` says nothing about which slot it addresses — MEASURED on the
merged seed: all 1,798 R5 rows were `%sN_0 names slot N but the frame has K
slots` with N ≫ K, i.e. a fresh counter read as a slot index (`%s142_0 = add
%s5, 0` in a 15-slot frame).  So the index comes from `Ctx.slots`
(`Cfg.slotTempsOf`: `add %f, 8k`, `add %s<k>, 8j`, transitively), a temp whose
definition is anything else is not a slot address, and the row is raised at the
instruction that USES the address.

The pair's SECOND component is a BYTE OFFSET (unit 6), not a second slot: the
address lives in slot `k` at byte `j`.

THE WIDTH IS PART OF THE GEOMETRY (the review's F4).  The bound is
`k*stride + j + width <= nslots*stride`, not `k < nslots`: at stride 8 a
`storel` is exactly one slot, so the span question never arose, but at stride 4
an 8-byte access at the LAST slot overruns the block by 4 bytes and the
index-only bound said nothing.  MEASURED on a w32 Vecfill emit: the frame-free
`alloc8 16` blocks of `Rt.gcScanValueArray`/`Rt.gcScavValueArray` carry
`%s3 = add %f, 12` and `storel`/`loadl` through it — 49 sites across 13 GC
defuns — and the index-only rule reported R5 0.  The 0-width `ret`-only shape
(`blit` n = 0) is a no-op either way; every other access is at least 1 byte. -/
def checkR5 (c : Ctx) : List Violation :=
  Id.run do
    let fname := c.f.name
    let ns := c.frame.nslots
    let stride := c.layout.slotStride
    let bytes := ns * stride
    let mut vs : List Violation := []
    for b in [0:c.f.blocks.size] do
      let blk := c.f.blocks.getD b Cfg.emptyBlock
      let locAt (i : Nat) : Loc := { func := fname, block := blk.label, idx := i }
      for i in [0:blk.body.size] do
        let ins := blk.body.getD i (.cmt "")
        for (t, w) in addrAccesses c.layout ins do
          match c.slots.get? t with
          | some (k, j) =>
            if k * stride + j + w > bytes then
              let place := s!"slot {k}{if j == 0 then "" else s!" + {j} bytes"}"
              let msg :=
                if w <= stride && k >= ns then
                  s!"%{t} is used as an address for {place} but the frame has {ns} slots"
                else
                  s!"%{t} takes a {w}-byte access at {place}, which runs past the block's {bytes} bytes ({ns} slots x {stride})"
              vs := { inv := "R5", loc := locAt i, msg } :: vs
          | none => pure ()
        match bumpValue c ins with
        | some n =>
          if n > ns then
            vs := { inv := "R5", loc := locAt i,
                    msg := s!"live bump {n} exceeds the frame's {ns} slots" } :: vs
        | none => pure ()
    -- `%lp = %f - 24` exactly, once, in the prologue
    if c.frame.kind == .native then
      let blk0 := c.f.blocks.getD 0 Cfg.emptyBlock
      let ok := blk0.body.any (fun i => match i with
        | .bin (some "lp") "l" "sub" (.tmp "f") (.con n) => n == liveFieldBack
        | _ => false)
      if !ok then
        vs := { inv := "R5", loc := { func := fname, block := blk0.label, idx := 0 },
                msg := s!"no `%lp = %f - {liveFieldBack}` in the prologue" } :: vs
    return vs

/-! ## R1 / R2 -/

/-- The tag wording an R2 row carries: which of the two misread tags the slot may
hold.  `Abi.unsafeTagBits` is exactly these two bits. -/
def tagWording (tags : Nat) : String :=
  let one := tags.testBit 1
  let seven := tags.testBit 7
  if one && seven then "tag 1 (HEAP pointer) or 7 (POISON)"
  else if seven then "tag 7 (POISON)"
  else if one then "tag 1 (HEAP pointer)"
  else "a tag the scan skips"

def checkR1R2 (calls : Calls) (mc : Std.HashSet String) (c : Ctx) (lv : Live)
    (og : Origins) (m : Masks) (fl : Flow) : List Violation :=
  Id.run do
    let fname := c.f.name
    let mut vs : List Violation := []
    if c.frame.kind != .native then return vs
    let entry := liveEntry c
    for b in [0:c.f.blocks.size] do
      let blk := c.f.blocks.getD b Cfg.emptyBlock
      -- R1b reads the SMALLEST entry `live`, R2 the LARGEST (see `liveEntry`).
      -- One walk when they agree, which is every block that saw no disagreement.
      let eHi := entry.2.getD b none
      let (beforeHi, _) := liveWalk c b eHi
      -- THE SLOT STATE AT EACH POINT OF THIS BLOCK (unit 4): the flow's entry
      -- state for the block, walked forward with the same transfer the
      -- fixpoint used.  An unreached block has no entry state, and the empty
      -- state IS "every slot TOP", so its calls read every slot as unsafe.
      let states := (blockWalk c og b ((fl.entry.getD b none).getD {})).1
      let beforeLo := if entry.1.getD b none == eHi then beforeHi else (liveWalk c b (entry.1.getD b none)).1
      let after := Live.walk c lv b
      -- THE REACHING-DEFINITIONS SET (unit 3, item 3).  `cur` is the
      -- site mask per multi-site NAME id at this instruction, walked forward
      -- from the block's converged entry; `singles` is every single-site
      -- name's own site (such a name has no `rdOut` entry).  A site that is
      -- not in this set cannot be the value in the register at this
      -- instruction, so R1a must not count it.
      let mut cur := c.vars.inAt c.cfg b
      let mut singles := c.vars.singleMask
      -- a single-site name defined in THIS block does not reach its own
      -- block's entry (the def below re-adds it where it is defined)
      for i in [0:blk.body.size] do
        match c.vars.defAt.getD b #[] |>.getD i none with
        | some s =>
          if (c.vars.singleMask &&& ((1 : Nat) <<< s)) != 0 then
            singles := singles - (singles &&& ((1 : Nat) <<< s))
        | none => pure ()
      for i in [0:blk.body.size] do
        let ins := blk.body.getD i (.cmt "")
        match ins with
        | .call _ _ target args =>
          if callIsSafepoint calls mc target then
            let loc : Loc := { func := fname, block := blk.label, idx := i }
            let liveCover := (beforeLo.getD i none).getD 0
            let liveHere := (beforeHi.getD i none).getD 0
            let afterHere := after.getD (i + 1) {}
            -- The site the call CREATES: live-out without being stale.
            let dstMask := match c.vars.defAt.getD b #[] |>.getD i none with
              | some s => (1 : Nat) <<< s
              | none => 0
            -- R1a: no heap-derived temp live ACROSS the call, counted over
            -- the sites that REACH it.
            let reach := singles ||| (cur.fold (fun a _ v => a ||| v) 0)
            let valLive := afterHere.temps &&& m.valTemps &&& reach
            match firstBit (valLive - (valLive &&& dstMask)) with
            | some sid =>
              vs := { inv := "R1", sub := "R1a", loc,
                      msg := s!"val temp %{c.vars.label.getD sid "?"} is live across a collecting call" } :: vs
            | none => pure ()
            -- R1b: every heap-derived slot live across the call is inside the bump.
            -- Against the SMALLEST entry `live`: the bump must cover the slot
            -- on EVERY path, so a narrower path is a violation.
            match firstBit ((afterHere.slots &&& m.valSlots) >>> liveCover) with
            | some d =>
              let k := d + liveCover
              vs := { inv := "R1", sub := "R1b", loc,
                      msg := s!"val slot %s{k} is live across the call but live = {liveCover}" } :: vs
            | none => pure ()
            -- R2: every scanned slot holds a scan-safe word AT THIS CALL, over
            -- the WIDEST window (`liveHere` = the largest entry `live`; more
            -- slots, never fewer).  The fact is the flow's, not the defun's.
            --
            -- POST-ESCAPE STATE (fix round, S2).  `states.getD i` is the state
            -- BEFORE instruction i, and a callee that receives a slot ADDRESS
            -- may write through it BEFORE its own first safepoint — that GC
            -- scans THIS frame.  So an escaping collecting call reads
            -- `escapeSlots`, the same erase the flow's transfer performs, i.e.
            -- the state the call leaves behind.
            let st := escapeSlots c target args (states.getD i {})
            match firstBit (Flow.unsafeAt fl.dom st &&& (((1 : Nat) <<< liveHere) - 1)) with
            | some k =>
              let f := st.slots.getD k Fact.top
              vs := { inv := "R2", loc,
                      msg := s!"scanned slot %s{k} may carry {tagWording f.tag} at the call (mask {f.tag}, live = {liveHere})" } :: vs
            | none => pure ()
        | _ => pure ()
        -- the definition this instruction performs is visible from the NEXT
        -- instruction on: it KILLS the name's other sites
        match c.vars.defAt.getD b #[] |>.getD i none with
        | some s =>
          let nm := c.vars.nameOf.getD s "?"
          match c.vars.nameId.get? nm with
          | some id => cur := cur.insert id ((1 : Nat) <<< s)
          | none => singles := singles ||| ((1 : Nat) <<< s)
        | none => pure ()
    return vs

/-! ## R6 — enter/leave balance -/

/-- The first index of a call that CANNOT RETURN inside a block, if any
(`Abi.isNoReturn`: `Rt.die`/`Rt.halt`/`exit`).  Everything after it in the block
is dead, and a frame that dies needs no unlink. -/
def deadAt (c : Ctx) (b : Nat) : Option Nat :=
  let body := (c.f.blocks.getD b Cfg.emptyBlock).body
  (List.range body.size).find? (fun i => match body.getD i (.cmt "") with
    | .call _ _ (.sym s) _ => isNoReturn s
    | .tcall _ (.sym s) _ => isNoReturn s
    | _ => false)

/-- The first instruction index of a block that LEAVES the defun: a `tcall`.
The block's own jump (`ret`/`hlt`) leaves at index = body.size. -/
def tcallAt (c : Ctx) (b : Nat) : Option Nat :=
  let body := (c.f.blocks.getD b Cfg.emptyBlock).body
  (List.range body.size).find? (fun i => match body.getD i (.cmt "") with
    | .tcall _ _ _ => true
    | _ => false)

/-- The blocks reachable from the entry (a block with no predecessor and no
entry edge is dead code the emitter does not produce, but an unreachable block
must not be reported: its post-dominator set is vacuous). -/
def reachableFrom (c : Cfg) : Array Bool :=
  Id.run do
    let n := c.succs.size
    let mut seen : Array Bool := Array.replicate n false
    if n == 0 then return seen
    let mut stack : Array Nat := #[0]
    seen := seen.set! 0 true
    while stack.size > 0 do
      let b := stack.back!
      stack := stack.pop
      for s in (c.succs.getD b #[]) do
        if s < n && !(seen.getD s false) then
          seen := seen.set! s true
          stack := stack.push s
    return seen

def checkR6 (c : Ctx) : List Violation :=
  Id.run do
    let fname := c.f.name
    let mut vs : List Violation := []
    -- a frame that never JOINS the chain has no leave to be balanced
    if c.frame.kind != .native then return vs
    let n := c.f.blocks.size
    -- THE EMITTER SPLICES ONE UNLINK COPY PER EXIT SITE (`frameExitInsts`,
    -- Lower.elm:15793-15816, called from the `@ret` block and every tcall
    -- site), so the test is over the SET of unlink blocks and never a single
    -- reference: taking the first one reports every other exit site, which is
    -- MEASURED as 6850 false rows on the seed.
    let mut linkAt : Option (Nat × Nat) := none
    let mut unlinkAt : Array (Option Nat) := Array.replicate n none
    for b in [0:n] do
      let body := (c.f.blocks.getD b Cfg.emptyBlock).body
      for i in [0:body.size] do
        let ins := body.getD i (.cmt "")
        if linkAt.isNone && isLinkStore ins then linkAt := some (b, i)
        if (unlinkAt.getD b none).isNone && isUnlinkStore ins then
          unlinkAt := unlinkAt.set! b (some i)
    match linkAt with
    | none => return vs
    | some _ => pure ()
    let mut unlinkMask : Nat := 0
    for b in [0:n] do
      if (unlinkAt.getD b none).isSome then unlinkMask := unlinkMask ||| ((1 : Nat) <<< b)
    let pdom := c.cfg.pdom
    let reach := reachableFrom c.cfg
    for b in [0:n] do
      let blk := c.f.blocks.getD b Cfg.emptyBlock
      if reach.getD b false then
        let dead := deadAt c b
        let tc := tcallAt c b
        let loc (i : Nat) : Loc := { func := fname, block := blk.label, idx := i }
        -- every path from `b` to an exit passes a block that runs the unlink
        -- (bit `b` is always set in `pdom b`, so a block that DOES unlink is
        -- covered by the same test)
        let guarded := ((pdom.getD b 0) &&& unlinkMask) != 0
        -- …but for a TCALL that bit is `b` ITSELF, and a block holding a tcall
        -- exits there (its successors are empty), so `pdom b` is `{b}` and
        -- `guarded` degenerates to "the block unlinks SOMEWHERE" — which makes
        -- the ORDER test below dead.  The tcall arm therefore masks the block's
        -- own bit out and lets `before` decide; the jump arm keeps `guarded`
        -- (an unlink anywhere before a `ret` is in time).
        let ownBit := (pdom.getD b 0) &&& ((1 : Nat) <<< b)
        let guardedOther := (((pdom.getD b 0) - ownBit) &&& unlinkMask) != 0
        match tc with
        | some t =>
          -- inside `b` itself the ORDER matters: an unlink after the tcall is
          -- too late
          let before := match unlinkAt.getD b none with
            | some u => u < t
            | none => false
          let live : Bool := match dead with
            | some d => t < d
            | none => true
          if live && !before && !guardedOther then
            vs := { inv := "R6", loc := loc t,
                    msg := "a tcall leaves the defun without the frame unlink" } :: vs
        | none => pure ()
        -- the block's own jump: `ret`/`hlt` leave at the end of the body
        let ends : Bool := match blk.jump with
          | .ret _ => true
          | .hlt => true
          | _ => false
        if ends && dead.isNone && !guarded then
          let what := match blk.jump with
            | .hlt => "hlt"
            | _ => "ret"
          vs := { inv := "R6", loc := loc blk.body.size,
                  msg := s!"a {what} leaves the defun without the frame unlink" } :: vs
    return vs

end Midcval
