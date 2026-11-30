/-
midcval — Origin: the value facts computed from the text — a ROOTING half
(`heap`), a TAG-SET half (`tag`) and an IS-THE-POINTER half (`ptr`) — per
definition site and per slot.

SCOPE.  One forward MAY analysis per defun, keyed by the DEFINITION SITES
`Cfg.Vars` numbers.  A fact is four independent fields:

  heap : Bool   may this word be (or be DERIVED FROM) a TAGGED HEAP POINTER?
                Joins by `||`.  This is R1a's and R3's predicate ("may be
                heap-derived", plan §2 D1/D2): a masked interior pointer
                `%t10 = and %t0, -8` KEEPS `heap` — it is scan-safe but goes
                STALE across a collection, so R1a firing on it is correct.
  tag  : Nat    the SET of possible low-three-bit tags, as an 8-bit mask.
                Joins by `|||`.
  tagNotPtr : Nat  the tags this word may carry WHEN IT IS NOT THE TAGGED
                POINTER (0 when it IS, `tag` otherwise).  Joins by `|||`.
                `tag` and `tagNotPtr` together are R2's predicate
                (`Abi.isScanSafe`): tag 7 (the poison) must be impossible, and
                tag 1 must be impossible for a word that is not the pointer —
                so a GENUINE Value is safe (following it is the relocation the
                program needs) and an interior address (`%c = add %v, 8`,
                whose `%c - 1` is not a header, runtime.mid:8822-8824) is not.
  ptr  : Bool   IS this word the TAGGED POINTER ITSELF (not a derivative)?
                Joins by `||`.  Kept as the origin's own record and read by
                `Soundness.Fact.le`; R2 does NOT read it — a Bool IS-property
                joined with `||` laundered an interior tag-1 word into "is the
                pointer, hence safe" (review B1'), which is why the predicate
                is the two MAY masks above.

THE TAG HALF IS A REFERENCE MODEL OF THE COLLECTOR (MEASURED,
runtime.mid:6983-7003 `Rt.gcScavValue`, the WORD ARM): `tag = v & 7`; tag 1 →
the word is FOLLOWED as a heap pointer and re-tagged in place; tag 7 → POISON →
`Rt.gcVD` dies loudly; EVERY OTHER TAG → an immediate, SKIPPED.  So scan-safety
is a predicate on the low three bits, and the transfers below are EXACT where
the text makes them exact (plan §2 D1, checked by the exhaustive `#eval` at the
end of this file — 5 ops x 64 concrete tag pairs, asserted, not inspected):

  constant n              → {n & 7}                    EXACT
  `op x, y` for op in and/or/xor/add/sub → {(a op b) & 7 | a ∈ tags(x),
                            b ∈ tags(y)}                EXACT (no carry enters
                                                        bits 0-2 from above)
  `shl x, k` k ≥ 3        → {0}     the fixnum encode `(n << 3)`   EXACT
  `shl x, k` k < 3        → 0xFF    bits k..k+2 of x are above the mask
  `sar`/`shr`/`mul`/`div` → 0xFF    a decode: higher bits enter
  `extsw`/`extuw`         → tags(x)  a sign/zero EXTENSION keeps the low bits
  `loadl %s<k>`           → the slot's mask; through anything else → 0xFF
  `call $q_*`             → {1}     a Value (a heap object's word has tag 1)
  extern/`rt_*` word      → 0xFF    deny by default: a pid with low bits 001
                                     WOULD be followed, so a row there is
                                     correct, not noise
  `x op x` (xor/sub)           → {0}   the emit's ZERO IDIOM; `x and x` / `x or
                                     x` are `x`, NOT 0, so they are NOT this arm
                                     (MEASURED: 46 seed self-`or` sites)

A WORD READ FROM A CELL IS A VALUE.  `loadl` through a PAYLOAD-CELL address
(`Cfg.cellTempsOf`: `and %y, -8`, then `add %cell, 8k` for an 8-aligned k >= 0
— an object's `l` cell) or through a frame SLOT (whose fact the load carries)
yields the cell's CONTENT, which the emit's contract says is a VAL or the
constant 0 (docs/mid-c.md §3 contract 1): a fixnum or a tagged pointer, i.e.
`Fact.valueCell`.  A `blit` out of such a cell copies the same word.  An address
the text does not resolve — a call result, a NEGATIVE offset (a HEADER word, not
a cell), an unknown temp — stays TOP, which is what keeps a header word or a
byte cursor a row.

WHY `heap`, `tag`, `tagNotPtr` AND `ptr` ARE SEPARATE.  Taken alone, the mask
predicate "neither 1 nor 7 possible" UNSAFE-flags every stored Value, because a
heap Value's own word HAS tag 1 — that is the tag the collector follows,
correctly.  So R2's safe-ness is `tag ∩ {7} = ∅ ∧ tagNotPtr ∩ {1} = ∅`: a
GENUINE pointer is safe (the scan follows it, and that is the relocation the
program needs), an immediate is safe (the scan skips it), and anything else is
the C1 class.  `tagNotPtr` is the tag set a word has WHEN IT IS NOT THE POINTER,
which is why the two masks are what make the JOIN sound: `ptr` is an
IS-property, so `a.ptr || b.ptr` says one arm IS the pointer for the whole join,
and a word that is a Value on one path and an interior `add %v, 8` on another
became scan-safe on both (review B1').  Both masks are MAY sets, so `|||` is
exactly right.  `heap` is NOT that predicate and must not be used as one: it is
"may be derived from", and every interior address a Value's arithmetic produces
keeps it.  This is the plan's D1 predicate repaired by the contract R2 already
encoded (`a VAL or the constant 0`), and it is what makes the tag lattice
sharpen R2 instead of refuting it.

STATUS.  The lattice has height 2 + 8 bits, so the fixpoint reaches its least
fixed point in a few passes; the loop is bounded and reports `converged = false`
if the bound is hit, which the caller turns into `exit 2`.  This
OVER-approximates `heap` (sound for rooting) and may report a raw-word result of
a `q_Rt_*` defun as `heap` — the plan's D4 imprecision, MEASURED by the run and
reported, not fixed here (plan §8 Q1).
-/

import Std
import Midcval.Cfg

namespace Midcval

/-! ## 1. The tag arithmetic (the reference model of the scan rule) -/

/-- The tag bits a constant carries: `n & 7`, as a one-bit mask. -/
def tagOfConst (n : Int) : Nat := (1 : Nat) <<< (n % 8).toNat

/-- The tag of `a op b` for two CONCRETE tags, both in `0..7`. -/
def tagPair (op : String) (a b : Nat) : Nat :=
  if op == "and" then a &&& b
  else if op == "or" then a ||| b
  else if op == "xor" then a ^^^ b
  else if op == "add" then (a + b) % 8
  else if op == "sub" then (a + 8 - b) % 8
  else 0

/-- The tag mask of `a op b` for two tag MASKS: every pair of possible tags,
each pair's result.  Iterates over the SET bits only, so the common case (two
singletons, i.e. one pair) costs one step and the worst case (two full masks)
costs 64. -/
@[inline] def tagSetOp (op : String) (a b : Nat) : Nat :=
  Id.run do
    let mut r : Nat := 0
    let mut ai := a &&& 0xFF
    while ai != 0 do
      let t := (firstBit ai).getD 0
      ai := ai - (ai &&& ((1 : Nat) <<< t))
      let mut bi := b &&& 0xFF
      while bi != 0 do
        let u := (firstBit bi).getD 0
        bi := bi - (bi &&& ((1 : Nat) <<< u))
        r := r ||| ((1 : Nat) <<< tagPair op t u)
    return r

/-! ## 2. The fact -/

/-- What one word may be.  `bot` is the fixpoint's starting point, `top` is
deny-by-default.  The fields are MAY analyses: the join is `||` / `|||`.

`tag` and `tagNotPtr` are the two masks R2 reads (`Abi.isScanSafe`): `tag` is
every tag the word may carry, `tagNotPtr` the tags it may carry when it is NOT
the pointer (0 when it IS, `tag` otherwise).  Both are MAY sets, which is what
makes `|||` a SOUND join — a single `ptr : Bool` is an IS-property, and joining
one with `||` laundered an interior tag-1 word into "is the pointer, hence
scan-safe" (review B1').  `ptr` is kept as the origin's own record and is NOT
read by R2; `Fact.top.ptr` is `false` (review S1) so an unknown word is never
claimed to BE the pointer. -/
structure Fact where
  heap : Bool
  tag : Nat
  tagNotPtr : Nat
  ptr : Bool
  deriving Repr, Inhabited, BEq

def Fact.bot : Fact := { heap := false, tag := 0, tagNotPtr := 0, ptr := false }

def Fact.top : Fact := { heap := true, tag := 0xFF, tagNotPtr := 0xFF, ptr := false }

def Fact.join (a b : Fact) : Fact :=
  { heap := a.heap || b.heap, tag := a.tag ||| b.tag, tagNotPtr := a.tagNotPtr ||| b.tagNotPtr,
    ptr := a.ptr || b.ptr }

/-- A `q_*` call result (a Value): it may be a heap pointer, its word's tag is
the one the collector follows, it IS that pointer (the scan's follow is the
relocation the program needs), so NO tag is possible while it is not one. -/
def Fact.val : Fact := { heap := true, tag := (1 : Nat) <<< 1, tagNotPtr := 0, ptr := true }

/-- The content of a VALUE CELL — a heap object's `l` cell (a record field, a
vector element, a registry cell) or an `l` PARAM, which the ABI declares a Value
by deny-by-default.  Such a word is a fixnum (tag 0) or a tagged pointer (tag 1,
which the scan FOLLOWS and that is the relocation the program needs), so it is
SCAN-SAFE whatever its tag: `tag` is `{0, 1}` and the only tag it can carry
while NOT being the pointer is 0, which is `Abi.isScanSafe`'s second conjunct.

WHY THIS IS A FACT AND NOT AN `isV` DISJUNCT.  "This word is a Value" is a
property of a WORD, and the fact lattice's join is a MAY-union: a `Bool` isV
joined with `||` would say "one arm is a Value, hence the join is scan-safe",
which is exactly the laundering review B1' blocked on (`ptr`, an IS-property,
joined with `||`).  Encoding the same knowledge as the tag set the Value can
carry keeps the join a set-union, so a Value joined with an arithmetic word is
`tag = {0,1} ∪ tags(word)` and `tagNotPtr` keeps the arithmetic arm's tag 1 —
UNSAFE, as it must be.  A Value's own fact is safe; a JOIN with one is safe only
if every arm is.

`Fact.val` narrows `tag` to `{1}` (the pointer-result shape a `q_*` result is
usually read as); a cell's content may also be a fixnum, so this fact carries
the full `{0,1}`.  Both have `tagNotPtr = 0` and are safe; the difference is the
mask an R2 message prints. -/
def Fact.valueCell : Fact :=
  { heap := true, tag := ((1 : Nat) <<< 0) ||| ((1 : Nat) <<< 1), tagNotPtr := (1 : Nat) <<< 0,
    ptr := true }

/-- A computed word whose tag the text does not determine. -/
def Fact.word : Fact := { heap := false, tag := 0xFF, tagNotPtr := 0xFF, ptr := false }

/-- A proven address (a frame slot, a raw block): not heap-derived, tag unknown
from the text (an 8-aligned address has tag 0 in practice, but the text does
not say so — deny by default), and NOT a tagged pointer. -/
def Fact.addr : Fact := { heap := false, tag := 0xFF, tagNotPtr := 0xFF, ptr := false }

/-- The fact of a CALL RESULT, from `Abi.externOrigin`'s table.  Only the `val`
origin may be the tagged pointer; a `rawptr`/`word` result (a `malloc` block, a
`read` count) is not. -/
def Fact.ofOrigin (o : Origin) : Fact :=
  if o.isVal then Fact.val else Fact.addr

/-! ## 3. Operand facts, from the reaching-definitions map -/

/-- The join of every site a bitmask names.  A mask of 0 means "no reaching
site known", which is TOP, never bottom. -/
@[inline] def factJoinOver (m : Nat) (site : Array Fact) : Fact :=
  if m == 0 then Fact.top
  else
    Id.run do
      let mut f : Fact := Fact.bot
      let mut m := m
      while m != 0 do
        let i := (firstBit m).getD 0
        m := m - (m &&& ((1 : Nat) <<< i))
        f := Fact.join f (site.getD i Fact.top)
      return f

@[inline] def factOfArg (vs : Vars) (rd : Std.HashMap Nat Nat) (site : Array Fact) (a : Arg) : Fact :=
  match a with
  | .con n => { heap := false, tag := tagOfConst n, tagNotPtr := tagOfConst n, ptr := false }
  | .sym _ => Fact.addr
  | .tmp s =>
    let m := vs.sitesOf rd s
    if m == 0 then
      -- a temp with no site: a frame temp is a proven address, anything else
      -- is unknown (deny by default)
      if frameTemps.contains s then Fact.addr else Fact.top
    else factJoinOver m site

/-! ## 4. The transfer of one definition -/

/-- The `shl` arm: a shift of 3 or more leaves only zeros in the low three
bits; a smaller shift reads bits above the mask, so it is unknown.  A shift is
not the pointer, whatever it was computed from. -/
def shlFact (op : String) (a b : Arg) (fa fb : Fact) : Fact :=
  match b with
  | .con n =>
    if n >= 3 then { heap := fa.heap, tag := (1 : Nat) <<< 0, tagNotPtr := (1 : Nat) <<< 0, ptr := false }
    else { heap := fa.heap, tag := 0xFF, tagNotPtr := 0xFF, ptr := false }
  | _ => { heap := fa.heap, tag := 0xFF, tagNotPtr := 0xFF, ptr := false }

/-- The two masks a `bin` arm's result carries.  A `bin` result never IS the
tagged pointer (`add %v, 8` is an interior address), so EVERY tag it may carry
is a tag it may carry while NOT being the pointer: `tagNotPtr` is the same set
as `tag`.  Both components come from here so the exhaustive check at the end of
this file can pin both over the 320 concrete cases — a `tagNotPtr` computed from
the operands' `tagNotPtr` masks instead would be WRONG (it would drop the
interior tag of a Value-derived address to `0`). -/
@[inline] def binMasks (op : String) (fa fb : Fact) : Nat × Nat :=
  let m := tagSetOp op fa.tag fb.tag
  (m, m)

/-- The fact a `bin`/`cmp`/`unary`/`load`/`call`/`alloc` definition produces. -/
@[inline] def factOfDef (c : Ctx) (rd : Std.HashMap Nat Nat) (site : Array Fact)
    (slots : Std.HashMap Nat Fact) (i : Inst) : Option Fact :=
  match i with
  | .bin (some d) ty op a b =>
    let fa := factOfArg c.vars rd site a
    let fb := factOfArg c.vars rd site b
    -- NOTHING a `bin` op produces IS the tagged pointer: `add %v, 8` is an
    -- interior address, `and %v, -8` the payload address, `or %v, 1` a
    -- re-tag.  Each may still be heap-DERIVED (`heap`), which is R1a's fact.
    let f : Fact :=
      if a == b && (op == "xor" || op == "sub") then
        -- the emit's ZERO IDIOM: `xor %t, %t` / `sub %t, %t` is the constant 0
        { heap := false, tag := (1 : Nat) <<< 0, tagNotPtr := (1 : Nat) <<< 0, ptr := false }
      else if op == "and" then
        -- `and x, C`: a constant whose low three bits are SET extracts an
        -- IMMEDIATE (the result is below 8), so it cannot be a heap pointer;
        -- with C's low bits clear the result may still be one (`and %t0, -8` is
        -- the payload address, which R1a must still see as heap-derived).
        let keep := match b with
          | .con n => (n % 8).toNat == 0
          | _ => true
        let (mt, mn) := binMasks op fa fb
        { heap := (fa.heap || fb.heap) && keep, tag := mt, tagNotPtr := mn, ptr := false }
      else if op == "or" || op == "xor" || op == "add" || op == "sub" then
        let (mt, mn) := binMasks op fa fb
        { heap := fa.heap || fb.heap, tag := mt, tagNotPtr := mn, ptr := false }
      else if op == "shl" then shlFact op a b fa fb
      else Fact.word
    if c.slots.contains d then some Fact.addr
    else if frameTemps.contains d then some Fact.addr
    else some f
  | .cmp (some _) _ _ _ _ =>
    -- a comparison yields 0 or 1: tag 0 or tag 1, never a heap pointer
    some { heap := false, tag := ((1 : Nat) <<< 0) ||| ((1 : Nat) <<< 1),
           tagNotPtr := ((1 : Nat) <<< 0) ||| ((1 : Nat) <<< 1), ptr := false }
  | .unary (some d) _ op a =>
    let fa := factOfArg c.vars rd site a
    if frameTemps.contains d then some Fact.addr
    else if op == "extsw" || op == "extuw" then
      -- an extension keeps the low bits (and so the tag SET) but does not
      -- establish that the word IS the pointer: a 32-bit truncation of a
      -- pointer above 2^31 is a different word, so `ptr` is not carried — and
      -- every tag the result may carry is one it may carry as a non-pointer
      some { heap := fa.heap, tag := fa.tag, tagNotPtr := fa.tag, ptr := false }
    else some Fact.word
  | .load (some d) _ op a =>
    if frameTemps.contains d then some Fact.addr
    else if c.layout.isWordLoad op then
      match slotOf c.slots a with
      | some k => some (slots.getD k Fact.top)
      | none =>
        match a with
        | .tmp x =>
          -- A PAYLOAD CELL: the word AT a cell address is a VALUE, so it is
          -- scan-safe whatever its tag.  An address the text does not resolve
          -- is TOP (deny by default) and a NEGATIVE offset is a header word,
          -- which `cellTempsOf` never classifies as a cell.
          if c.cells.contains x then some Fact.valueCell
          else if frameTemps.contains x then some Fact.addr else some Fact.top
        | .sym _ => some Fact.addr
        | _ => some Fact.top
    else some Fact.word
  | .alloc d _ => if frameTemps.contains d then some Fact.addr else some Fact.addr
  | .call (some d) _ target _ =>
    if frameTemps.contains d then some Fact.addr
    else
      match target with
      | .sym s => some (Fact.ofOrigin (externOrigin s))
      | _ => some Fact.val
  | _ => none

/-- The facts a `blit` writes, one pair per destination slot.

A blit whose SOURCE and DESTINATION are both 8-ALIGNED slot addresses and whose
byte count is a multiple of 8 copies slot `ks+w` into slot `kd+w`: each
destination gets ITS OWN source slot's fact (`getSlot`), not the first one's —
`blit %s1, %s3, 16` writes slot 3 from slot 1 and slot 4 from slot 2, and giving
slot 4 slot 1's fact is exactly the unsound answer.  Everything else is TOP per
covered destination slot (`Cfg.overlapSlots`): an unaligned alias on either side
(a partial word at a non-zero offset straddles two slots), a byte count that is
not a multiple of 8, or a source alias that is not aligned.  A source that is
not a slot address at all (a payload cell, an `l` param) has no per-slot
pairing: the FIRST destination slot keeps the fact the source address itself
carries — today's answer for `blit %cell, %s0, 8` — and any further slot is TOP.

Shared by `factOfStores` (defun-wide map) and `Flow.transfer` (the flow state),
so the two analyses cannot disagree about what a blit wrote. -/
def blitFacts (stride : Nat) (slots : Std.HashMap String (Nat × Nat)) (src dst : Arg) (n : Int)
    (srcFact : Fact) (getSlot : Nat → Fact) : List (Nat × Fact) :=
  let nb := n.toNat
  match slotBytes slots src, slotBytes slots dst with
  | some (ks, 0), some (kd, 0) =>
    if nb % stride == 0 then
      (List.range (nb / stride)).map (fun w => (kd + w, getSlot (ks + w)))
    else (overlapSlots stride slots dst nb).map (fun k => (k, Fact.top))
  | some _, some _ => (overlapSlots stride slots dst nb).map (fun k => (k, Fact.top))
  | _, none => []
  | none, some (kd, 0) =>
    (List.range (max 1 (nb / stride))).map (fun w => (kd + w, if w == 0 then srcFact else Fact.top))
  | none, some _ => (overlapSlots stride slots dst nb).map (fun k => (k, Fact.top))

/-- The slot writes an instruction performs, with the fact written.

ONLY an 8-ALIGNED `storel` WRITES THE STORED VALUE'S FACT, and only into its
own slot.  The collector reads the whole 8-byte word, so a NARROW store
(`storew`/`storeh`/`storeb`) leaves the upper half of the slot stale — a word
whose low three bits are the stored value's and whose rest is whatever was
there — and `stored` writes 8 bytes of double bits.  Neither is a Value, so both
write TOP.  A store through an UNALIGNED alias (`%p = add %s0, 4`) writes TOP to
EVERY slot it overlaps: bytes 4..12 of the frame clobber the upper half of slot
0 and the lower half of slot 1, so neither slot's 8-byte word is the value's.
This is the same rule `Flow.transfer` takes; the two analyses must not disagree
about what a store wrote. -/
@[inline] def factOfStores (c : Ctx) (rd : Std.HashMap Nat Nat) (site : Array Fact)
    (slots : Std.HashMap Nat Fact) (i : Inst) : List (Nat × Fact) :=
  match i with
  | .store op v addr =>
    let f := match slotBytes c.slots addr with
      | some (_, 0) => if c.layout.isWordStore op then factOfArg c.vars rd site v else Fact.top
      | _ => Fact.top
    (overlapSlots c.layout.slotStride c.slots addr (storeWidth op)).map (fun k => (k, f))
  | .blit src dst n =>
    -- `blit %s<k>, %s<j>, 8` copies slot k's CONTENT into slot j, so the fact
    -- written is the SOURCE SLOT's, not the source address temp's.  A blit out
    -- of a PAYLOAD CELL copies a VALUE (the same word a `loadl` through that
    -- address would read); anything else falls back to the address's own fact.
    let f := match slotOf c.slots src with
      | some k => slots.getD k Fact.top
      | none =>
        match src with
        | .tmp x => if c.cells.contains x then Fact.valueCell else factOfArg c.vars rd site src
        | _ => factOfArg c.vars rd site src
    blitFacts c.layout.slotStride c.slots src dst n f (fun k => slots.getD k Fact.top)
  | _ => []

/-! ## 5. The USE SHAPE — which names the defun only ever treats as INTEGERS

`heap` answers "may this word be, or be derived from, a tagged heap pointer".
For a name whose DEFINITION SITES disagree — the emit's three-way unbox:
`extsw %t9` (an int) | `loadl %t11` (a payload cell, `Fact.valueCell`) |
`sar %t0, 3` (a decode) — the join is `heap = true` on the strength of ONE arm,
and R1a/R3 then report the name at every safepoint it is live across even when
every USE of it is integer arithmetic (`add %t8, %t55`).  The program unboxed an
INTEGER: the typechecker's guarantee is that the cell held a fixnum, and the
validator defers to the typechecker exactly where the typechecker speaks.  So
the pass below CLEARS `heap` on the sites of a name the defun only ever uses as
an integer.

WHAT IT NEVER CLEARS.  The safety of the whole pass is these three sets, and a
name in any of them is never refined:

  VALUE uses (`UseInfo.values`) — the word is read as a tagged word or as a heap
    pointer: a mask that CLEARS high bits (`and x, 7`, `and x, -8`, `and x, 15`
    — the result cannot be a pointer, so `x` was a tagged word), a small
    positive low-bit mask (`or x, 1` the re-tag, `xor x, c` for `0 < c < 8`),
    `sub x, 1` (the untag), an `l`-class call argument, an `env` argument, an
    indirect call target, `ret`, a `storel`/`stored` of the word, and every op
    outside the integer vocabulary below (deny by default).  The mask list is
    NOT exhaustive of `and`: the two FULL-WIDTH masks `and x, -1` and
    `and x, 4294967295` are zero/sign extensions and stay INTEGER uses
    (`clearsHighBits`), so they block nothing by themselves — but the copy they
    make carries `x`'s word, so a dereference of the RESULT blocks `x` (below).
    The `4294967295` mask is a 32-bit TRUNCATION of an `l` (an `l` word that
    fits in 32 bits is unchanged, any other is not), so reading it as an
    integer is conservative exactly where it can matter.
  ADDRESS uses (`UseInfo.addrs`) — the word IS an address: the operand of a
    `load`, the address of a `store`, either side of a `blit`.
  DERIVED-FROM-A-NON-INTEGER uses — the word is an operand whose RESULT is a
    value or an address use (`%p = add %t8, 8`, then `loadl %p`; `%p = or %v,
    %z`, then `loadl %p`).  This is the arm D1 requires and the reason
    `add %t8, 24` is not by itself proof of an integer: the same op computes
    the interior address, so the closure is BACKWARD over the derivation edges
    (`UseInfo.edges`, `binEdges`).  The edge set is the COPIES and the
    derivations through TEMPS: `add`/`sub` record both operands whatever their
    shapes and whatever the result class, every other op records both operands
    when BOTH are temps, and a temp operand of an IDENTITY constant (`and x,
    -1`, `or x, 0`, `mul x, 1`, `shl x, 0`, …) makes an edge too — but the
    non-`add`/`sub` arms only for a WORD-class (`=l`) destination.  A `=d`
    (float64) or `=w` (32-bit) result is not a pointer: the IL has no pointer
    of either class, so nothing pointer-shaped can be DERIVED through such a
    bin (`%t16 =d div %t7, %t15` then `stored %t16` does not make `%t7` an
    address; it is a float).  A DIRECT use of a `=d`/`=w` result is still a
    value or an address use of THAT result, and the arms above record it.
    A copy is not a derivation the closure
    may stop at (fix round S1: before it, a pointer copied through `or x, 0`
    and then dereferenced lost its row) and the IL has no `copy` mnemonic, so
    a copy spelled through a TEMP (`%p = or %v, %z` with `%z` a temp that is 0
    at run time) must make an edge as well (fix round N1': only identity
    CONSTANTS did).  A NON-identity constant operand (`div x, 1048576`) records
    NO edge: that result is a scale the pass already reads as an integer use,
    and blocking `x` on it would cost a row for a word the program never
    follows as a pointer — the uniform "every temp operand" rule added 4
    BigLitRepro and 6 full-emit rows that way, and only the full emit's
    `q_Rt_x2elogBase` pair is the temp-on-temp class this rule keeps, so N1'
    is scoped to copies and temp-on-temp derivations.

INTEGER uses (`UseInfo.ints`, `UseInfo.cands`) — the word is treated as an
integer: an operand of `sar`/`shr`/`shl`/`mul`/`div`/`rem`/`udiv`/`urem`, of a
`cmp`, of an `ext*`; the value of a NARROW store (`storew`/`storeh`/`storeb`); a
`jnz` condition; a `w`-class call argument; and an operand of
`add`/`sub`/`and`/`or`/`xor` whose OTHER operand is a constant (not one of the
tag idioms above) or a name already known to be an integer — the propagation
D3 asks for, a forward fixed point along `cands`.

A name is refined iff it has AT LEAST ONE integer use and NO value, address or
derived-from-a-non-integer use.  A name with no uses at all is not refined.

IN ONE LINE: the validator may adopt the program's view of a word as an INTEGER
and never its view of a word as an ADDRESS (D1).  An untagged pointer into a
moving heap object held across a collecting call is the byte-cursor hazard
(#360/#370) and a row on it is correct.

WHERE IT RUNS.  `Origins.compute` calls `refineUseShape` AFTER the fixpoint
converges and before it returns, so a refined `heap` never feeds back into
another site's fact through `factOfArg` (D2).  `heap` is read ONLY by
`Masks.ofCtx` (Safepoints.lean:162 `valTemps`, :167 `valSlots` — MEASURED by
grep: no other module reads the field), never by `Abi.isScanSafe`, which reads
`tag`/`tagNotPtr` — and this pass touches neither, nor the `slot` map, so R2,
R1b and R5 cannot move. -/

/-- What one instruction says about the names it reads.  `values` and `addrs`
both BLOCK a refinement; `ints` is an unambiguous integer use; `cands` is an
integer use that depends on the OTHER operand (`none` = a constant, hence
already an integer); `edges` are the `add`/`sub` derivation pairs the backward
closure walks. -/
structure UseInfo where
  /-- names read as a tagged word or a heap pointer -/
  values : List String := []
  /-- names used as an ADDRESS -/
  addrs : List String := []
  /-- names with an unambiguous integer use -/
  ints : List String := []
  /-- candidate integer uses: the name, and its other operand (`none` = const) -/
  cands : List (String × Option String) := []
  /-- `(result, operand)` derivation pairs: both operands of an `add`/`sub`, both
  operands of any other bin op when both are temps, and the copied operand of an
  identity op (`x OP C`) — the last two only for a WORD-class (`=l`) result —
  walked BACKWARD when the result is read as a value or an address -/
  edges : List (String × String) := []
  /-- The `add`/`sub` subset of `edges`: the ARITHMETIC derivations, walked
  FORWARD-AND-BACK by the integer closure (§5's dual arm).  A `bin` that is not
  add/sub is absent: an `and`/`or` result is a mask or a copy, not a sum. -/
  arithEdges : List (String × String) := []
  deriving Inhabited

def UseInfo.merge (a b : UseInfo) : UseInfo :=
  { values := a.values ++ b.values, addrs := a.addrs ++ b.addrs, ints := a.ints ++ b.ints,
    cands := a.cands ++ b.cands, edges := a.edges ++ b.edges,
    arithEdges := a.arithEdges ++ b.arithEdges }

def UseInfo.ofList (us : List UseInfo) : UseInfo := us.foldl UseInfo.merge {}

/-- `and x, C` where `C` CLEARS high bits — the result cannot be a full pointer,
so `x` was read as a tagged word (or a bit field), never as a pointer.  The two
full-width masks the emit uses (`-1`, `4294967295`) are zero/sign EXTENSIONS and
stay integer operations. -/
def clearsHighBits (n : Int) : Bool := n != -1 && n != 4294967295

/-- `or`/`xor` with a small positive constant: the re-tag `or x, 1` and its
kind, which read `x` as a tagged word. -/
def lowBitMask (n : Int) : Bool := 0 < n && n < 8

/-- `x OP C` with `C` the IDENTITY of `OP` — `and x, -1` / `and x, 4294967295`
(zero/sign extension), `or x, 0` / `xor x, 0`, `mul x, 1` / `div x, 1` /
`udiv x, 1`, `shl x, 0` / `shr x, 0` / `sar x, 0` — is a COPY: the result is
`x`'s word, so the result DERIVES from `x` exactly as an `add` result does
(fix round S1).  `add`/`sub` are absent because `binEdges` records both of their
operands whatever the shapes, which already covers `add x, 0` / `sub x, 0`. -/
def identityOperand (op : String) (n : Int) : Bool :=
  match op with
  | "and" => n == -1 || n == 4294967295
  | "or" | "xor" => n == 0
  | "mul" | "div" | "udiv" => n == 1
  | "shl" | "shr" | "sar" => n == 0
  | _ => false

/-- `x OP C` and `C OP x` are the same copy for these. -/
def commutes (op : String) : Bool :=
  op == "and" || op == "or" || op == "xor" || op == "mul"

/-- The CONSTANT-operand arm of `binOperand`.  A mask that clears high bits, the
re-tag `or x, 1` (and `xor x, c` for `0 < c < 8`) and the untag `sub x, 1` read
`x` as a tagged word; every other constant is an integer use. -/
def binConstOperand (op : String) (n : Int) (t : String) : UseInfo :=
  if (op == "and" && clearsHighBits n) || ((op == "or" || op == "xor") && lowBitMask n)
      || (op == "sub" && n == 1) then
    { values := [t] }
  else { cands := [(t, none)] }

/-- The shape of `x`'s use as an operand of `x OP other`.  A SYMBOL operand is
neither: the text does not say whether the temp is a base or an offset, so the
temp is not an integer use. -/
def binOperand (op : String) (other x : Arg) : UseInfo :=
  match x with
  | .tmp t =>
    if op == "sar" || op == "shr" || op == "shl" || op == "mul" || op == "div"
        || op == "rem" || op == "udiv" || op == "urem" then
      { ints := [t] }
    else if op == "add" || op == "sub" || op == "and" || op == "or" || op == "xor" then
      match other with
      | .con n => binConstOperand op n t
      | .tmp u => { cands := [(t, some u)] }
      | .sym _ => { values := [t] }
    else { values := [t] }
  | _ => {}

/-- The DERIVATION edges of one `bin`: `(result, operand)` pairs the backward
closure walks.  `add`/`sub` derive from both operands whatever the shapes and
whatever the class — a result that turns out to be a value or an address blocks
its operands.  Every other op derives from its TEMP operands (both of them,
when both are temps: a copy through a temp, `%p = or %v, %z` with `%z` 0 at run
time, is a derivation the pass must not stop at) and through an IDENTITY
constant: `x OP C` is a COPY, so the result carries `x`'s word and a dereference
of it blocks `x` (fix round S1) — but ONLY for a WORD-class (`l`) destination:
a `=d`/`=s` (float64/float32) or `=w` (32-bit truncation) result is not a
pointer, so nothing pointer-shaped is derived through it (a direct use of that
result still blocks the result, in `binOperand`/`useInfo`'s other arms).
MEASURED inert on both emits (unit 9 review): 158,902 `=w` edges removed, 0
rows moved — the scoping fires only on text QBE itself rejects as ill-typed.
A NON-identity constant
operand (`div x, 1048576`) records NO edge: that result is a scale the pass
already reads as an integer use, and blocking `x` on it would cost a row for a
word the program never follows (fix round N1''). -/
def binEdges (d : Option String) (cls : String) (op : String) (a b : Arg) : List (String × String) :=
  match d with
  | none => []
  | some dd =>
    let edgeOf (x : Arg) : Option (String × String) := x.temp?.map (fun t => (dd, t))
    let copy (x other : Arg) : List (String × String) :=
      match x, other with
      | .tmp t, .con n => if identityOperand op n then [(dd, t)] else []
      | _, _ => []
    if op == "add" || op == "sub" then
      [a, b].filterMap edgeOf
    else if cls != "l" then
      []
    else
      match a, b with
      | .tmp _, .tmp _ => [a, b].filterMap edgeOf
      | _, _ => if commutes op then copy a b ++ copy b a else copy a b

/-- One `bin`. -/
def binInfo (d : Option String) (cls : String) (op : String) (a b : Arg) : UseInfo :=
  let es := binEdges d cls op a b
  { (binOperand op b a).merge (binOperand op a b) with
    edges := es,
    arithEdges := if op == "add" || op == "sub" then es else [] }

/-- The seats whose `l` parameter is a RAW WORD, not a Value: the BOXERS.
`Rt.boxInt(word) -> val` and `Rt.boxFloat(f64) -> val` are the emit's
`mknum`-family staging seats — they are handed an UNBOXED number and answer a
tagged word (`Abi.isAllocSeat` names both as allocation seats).  Reading their
`l` argument as a Value makes every unboxed integer handed to a boxer a "value
use", which holds the use-shape pass off a word the defun only ever treats as an
integer — MEASURED: `%a1` of `$main` (an `l` param handed to `Rt.boxInt`) was
490 of the 1,023 R1a rows on a w64 Vecfill emit. -/
def isBoxingSeat (sym : String) : Bool :=
  match demangleKey sym with
  | "Rt.boxInt" | "Rt.boxFloat" => true
  | _ => false

/-- The shape of a call's reads.  An `l` argument is a Value, a `w` argument an
integer, and an indirect target (a code address) is neither refined nor an
integer use.  The BOXERS are the exception (`isBoxingSeat`): their `l` argument
is the raw number they box. -/
def callInfo (target : Arg) (args : List CallArg) : UseInfo :=
  let tgt : UseInfo := match target with
    | .tmp t => { values := [t] }
    | _ => {}
  let boxer : Bool := match target with
    | .sym s => isBoxingSeat s
    | _ => false
  let one : CallArg → UseInfo
    | .val ty a =>
      if ty == "w" then { ints := a.temp?.toList }
      else if ty == "l" then
        if boxer then { ints := a.temp?.toList } else { values := a.temp?.toList }
      else {}
    | .env a => { values := a.temp?.toList }
    | .ellipsis => {}
  tgt.merge (UseInfo.ofList (args.map one))

/-- The shape of one instruction's reads. -/
def useInfo (i : Inst) : UseInfo :=
  match i with
  | .bin d cls op a b => binInfo d cls op a b
  | .cmp _ _ _ a b =>
    -- a comparison reads both words as integers
    { ints := [a, b].filterMap (fun x => x.temp?) }
  | .load _ _ _ a => { addrs := a.temp?.toList }
  | .unary _ _ op a =>
    if op == "extsw" || op == "extuw" || op == "extsb" || op == "extub"
        || op == "extsh" || op == "extuh" then { ints := a.temp?.toList }
    else { values := a.temp?.toList }
  | .store op v addr =>
    -- a NARROW store truncates the word: an integer.  A `storel`/`stored` of it
    -- writes a whole word into memory the collector scans: a Value.
    if op == "storew" || op == "storeh" || op == "storeb" then
      { ints := v.temp?.toList, addrs := addr.temp?.toList }
    else { values := v.temp?.toList, addrs := addr.temp?.toList }
  | .blit src dst _ => { addrs := src.temp?.toList ++ dst.temp?.toList }
  | .call _ _ target args => callInfo target args
  | .tcall _ target args => callInfo target args
  | .alloc _ _ => {}
  | .cmt _ => {}

/-- The shape of a block's jump: a `jnz` condition is an integer, a `ret` of a
word is a Value. -/
def jumpInfo : Jump → UseInfo
  | .jnz c _ _ => { ints := c.temp?.toList }
  | .ret (some a) => { values := a.temp?.toList }
  | _ => {}

/-- Every read of the defun, in text order. -/
def allUseInfos (f : Func) : List UseInfo :=
  f.blocks.toList.flatMap (fun b => b.body.toList.map useInfo ++ [jumpInfo b.jump])

/-- THE PASS: the names of `f` that the defun only ever treats as INTEGERS —
at least one integer use, and no value, address or derived-from-a-non-integer
use.  Both closures are worklists over the instruction stream, so the cost is
linear in the defun's uses per round and bounded by the number of names. -/
def integerNames (f : Func) : Std.HashSet String :=
  Id.run do
    let mut values : Std.HashSet String := {}
    let mut addrs : Std.HashSet String := {}
    let mut ints : Std.HashSet String := {}
    let mut cand0 : List String := []
    let mut candU : List (String × String) := []
    let mut edges : List (String × String) := []
    let mut arithEdges : List (String × String) := []
    for u in allUseInfos f do
      for nm in u.values do values := values.insert nm
      for nm in u.addrs do addrs := addrs.insert nm
      for nm in u.ints do ints := ints.insert nm
      for (t, o) in u.cands do
        match o with
        | some x => candU := (t, x) :: candU
        | none => cand0 := t :: cand0
      for e in u.edges do edges := e :: edges
      for e in u.arithEdges do arithEdges := e :: arithEdges
    -- (1) THE BACKWARD CLOSURE: a name derived into a value or an address is
    -- itself read as a pointer, whatever the op that derived it.
    let mut byDst : Std.HashMap String (List String) := {}
    for (d, s) in edges do byDst := byDst.insert d (s :: byDst.getD d [])
    let mut nonInt := values
    for nm in addrs do nonInt := nonInt.insert nm
    let mut work : Array String := nonInt.toArray
    while work.size > 0 do
      let nm := work.back!
      work := work.pop
      for s in byDst.getD nm [] do
        if !nonInt.contains s then
          nonInt := nonInt.insert s
          work := work.push s
    -- (2) THE INTEGER CLOSURE: the unambiguous integer uses, then the
    -- candidates whose other operand is a constant or an already-known integer.
    let mut byOther : Std.HashMap String (List String) := {}
    for (t, u) in candU do byOther := byOther.insert u (t :: byOther.getD u [])
    let mut intOK : Std.HashSet String := {}
    let mut work2 : Array String := #[]
    for nm in ints.toArray do
      if !nonInt.contains nm && !intOK.contains nm then
        intOK := intOK.insert nm
        work2 := work2.push nm
    for t in cand0 do
      if !nonInt.contains t && !intOK.contains t then
        intOK := intOK.insert t
        work2 := work2.push t
    while work2.size > 0 do
      let nm := work2.back!
      work2 := work2.pop
      for t in byOther.getD nm [] do
        if !nonInt.contains t && !intOK.contains t then
          intOK := intOK.insert t
          work2 := work2.push t
    -- (3) THE DUAL ARM: an ARITHMETIC result the defun treats as an integer was
    -- computed from integers.  `%t5`'s only use is `%t17 = add %t5, %t16`, and
    -- `%t17` is only shifted — the forward closure has no anchor, because both
    -- operands are each other's ONLY candidate (MEASURED: 498 of the 1,023 R1a
    -- rows on a w64 Vecfill emit are this pair).  So an `add`/`sub` edge
    -- (dst, src) with dst integer-OK makes src an integer use.  Nothing new is
    -- adopted: this is the same "the program only treats this word as an
    -- integer" premise, one hop along the sum; a name that is READ as a value or
    -- an address is in `nonInt` and is never refined either way.
    let mut byDstA : Std.HashMap String (List String) := {}
    for (d, sr) in arithEdges do byDstA := byDstA.insert d (sr :: byDstA.getD d [])
    let mut work3 : Array String := intOK.toArray
    while work3.size > 0 do
      let nm := work3.back!
      work3 := work3.pop
      for t in byDstA.getD nm [] do
        if !nonInt.contains t && !intOK.contains t then
          intOK := intOK.insert t
          work3 := work3.push t
    return intOK

/-- Clear `heap` on every site of a name the defun only ever treats as an
integer.  `tag`/`tagNotPtr`/`ptr` are untouched, so R2's predicate cannot move;
the `slot` map is untouched, so R1b/R2's slot facts cannot move. -/
def refineUseShape (c : Ctx) (site : Array Fact) : Array Fact :=
  Id.run do
    let ints := integerNames c.f
    if ints.isEmpty then return site
    let mut out := site
    for s in [0:c.vars.n] do
      if ints.contains (c.vars.nameOf.getD s "?") then
        out := out.set! s { out.getD s Fact.bot with heap := false }
    return out

/-! ## 6. The fixpoint -/

structure Origins where
  site : Array Fact
  slot : Std.HashMap Nat Fact
  converged : Bool
  passes : Nat := 0
  deriving Inhabited

/-- The forward fixpoint.  Each pass walks every block from its converged
reaching-definitions entry (`Vars.rdIn`), so an operand's fact is the join over
the sites that may reach it — the whole point of the site numbering. -/
def Origins.compute (c : Ctx) : Origins :=
  Id.run do
    let n := c.vars.n
    let mut site : Array Fact := Array.replicate n Fact.bot
    -- A PARAM is defined at entry, and WHAT it is comes from its CLASS: the
    -- ABI declares an `l` param a VALUE (deny by default, `Fact.valueCell`), so
    -- its site starts there — NOT at bottom (which would claim "no tag
    -- possible" and silently make every use of a param scan-safe) and NOT at
    -- TOP (which flags every param stored into a scanned slot — MEASURED:
    -- 9,344 such stores in the merged seed).
    --
    -- A `w` PARAM IS A RAW WORD, NOT A VALUE (u3 review should-fix [1]).  Its
    -- low three bits are arbitrary, so a store of one into a slot the `live`
    -- bump covers is exactly the word R2 exists for: seeded `valueCell` it was
    -- scan-safe and the row was HIDDEN.  Every class that is not `l` is TOP
    -- (deny by default) — a raw word may also be heap-derived (a masked
    -- pointer), and claiming it is not would hide an R1a/R3 row instead.  An
    -- `env` param is not in `params` at all (`Ssa.parseFuncHeader` keeps only
    -- `hasEnv`), so it reaches `factOfArg` with no site and is already TOP.
    for (nm, m) in c.vars.paramMask.toList do
      let pf := if c.vars.paramClass.getD nm "" == "l" then Fact.valueCell else Fact.top
      let mut mm := m
      while mm != 0 do
        let i := (firstBit mm).getD 0
        mm := mm - (mm &&& ((1 : Nat) <<< i))
        site := site.set! i pf
    let mut slots : Std.HashMap Nat Fact := {}
    let mut converged := false
    let mut pass := 0
    let mut changed := true
    while changed && pass < 12 do
      changed := false
      pass := pass + 1
      for b in [0:c.f.blocks.size] do
        let blk := c.f.blocks.getD b Cfg.emptyBlock
        let mut cur := c.vars.inAt c.cfg b
        for i in [0:blk.body.size] do
          let ins := blk.body.getD i (.cmt "")
          match factOfDef c cur site slots ins with
          | some f =>
            match c.vars.defAt.getD b #[] |>.getD i none with
            | some s =>
              let new := Fact.join (site.getD s Fact.bot) f
              if new != site.getD s Fact.bot then
                site := site.set! s new
                changed := true
            | none => pure ()
          | none => pure ()
          for (k, f) in factOfStores c cur site slots ins do
            let new := Fact.join (slots.getD k Fact.bot) f
            if new != slots.getD k Fact.bot then
              slots := slots.insert k new
              changed := true
          match c.vars.defAt.getD b #[] |>.getD i none with
          | some s =>
            match c.vars.nameId.get? (c.vars.nameOf.getD s "?") with
            | some id => cur := cur.insert id ((1 : Nat) <<< s)
            | none => pure ()
          | none => pure ()
      -- `slots` is threaded through the passes, so its own growth is the
      -- second convergence signal; both are monotone and both are checked.
    converged := !changed
    -- THE USE-SHAPE REFINEMENT (§5).  AFTER convergence and before the return:
    -- running it inside the loop would let a refined `heap` feed back into
    -- another site's fact through `factOfArg` (D2), which is the one way this
    -- pass could widen rather than narrow.
    site := refineUseShape c site
    return { site, slot := slots, converged, passes := pass }

/-! ## 7. The exhaustive check of the tag transfer (plan §3 S2)

The exactness claims in this file's header are CHECKED, not inspected: for every
op in {and, or, xor, add, sub} and every pair of concrete tags (a, b) in 0..7,
BOTH masks `binMasks` produces must be exactly `{ (a op b) & 7 }` — `tag` from
the operands' tag masks and `tagNotPtr` (the arm writes the same set, since a
`bin` result is never the pointer).  That is 5 x 64 = 320 cases per mask, and
the operand facts are REAL ones: `fa` is a pointer-shaped Value (tagNotPtr 0)
and `fb` an immediate, so an arm that derived `tagNotPtr` from the operands'
`tagNotPtr` masks would compute 0 and fail.  `tagTransferOK` is a Bool so the
check is one expression; `#guard` fails the BUILD if it is false (a printed
number nobody reads is not a gate).
-/

/-- For every op and every pair of concrete tags, BOTH masks the `bin` arm
writes equal the singleton set of the concrete result. -/
def tagTransferOK : Bool :=
  ["and", "or", "xor", "add", "sub"].all (fun op =>
    (List.range 8).all (fun a =>
      (List.range 8).all (fun b =>
        let fa : Fact := { heap := true, tag := (1 : Nat) <<< a, tagNotPtr := 0, ptr := true }
        let fb : Fact := { heap := false, tag := (1 : Nat) <<< b, tagNotPtr := (1 : Nat) <<< b, ptr := false }
        let (mt, mn) := binMasks op fa fb
        let want : Nat := (1 : Nat) <<< tagPair op a b
        mt == want && mn == want)))

#guard tagTransferOK

#eval do
  let ops := ["and", "or", "xor", "add", "sub"]
  let mut n := 0
  for op in ops do
    for a in [0:8] do
      for b in [0:8] do
        let fa : Fact := { heap := true, tag := (1 : Nat) <<< a, tagNotPtr := 0, ptr := true }
        let fb : Fact := { heap := false, tag := (1 : Nat) <<< b, tagNotPtr := (1 : Nat) <<< b, ptr := false }
        let (mt, mn) := binMasks op fa fb
        let want : Nat := (1 : Nat) <<< tagPair op a b
        if mt != want then
          IO.println s!"TAG-TRANSFER MISMATCH (tag) {op} {a} {b}: got {mt}, want {want}"
        if mn != want then
          IO.println s!"TAG-TRANSFER MISMATCH (tagNotPtr) {op} {a} {b}: got {mn}, want {want}"
        n := n + 1
  IO.println s!"TAG-TRANSFER EXHAUSTIVE: {n} cases (5 ops x 64 tag pairs) x 2 masks (tag, tagNotPtr), all exact"

/-! ## 8. The Value-cell fact's safety, checked at BUILD time

`Fact.valueCell` is the fact a payload-cell load (or an `l` param) carries.  Its
claim — "scan-safe whatever its tag" — is two mask facts, and both are `#guard`ed
here so a later edit that widens the tag set fails the BUILD rather than quietly
re-firing R2 on every stored Value.  `Soundness.valueCell_isScanSafe` is the same
claim as a theorem. -/

#guard isScanSafe Fact.valueCell.tagNotPtr Fact.valueCell.tag
#guard Fact.valueCell.tag == 3 && Fact.valueCell.tagNotPtr == 1

/-! ## 9. The use-shape pass, checked at BUILD time

The pass of §5 is the one part of this file whose answer is a JUDGEMENT about the
program's intent, so its two directions are pinned here by a toy defun run
through the REAL pipeline (`parseSsa` → `Ctx.ofFunc` → `Origins.compute`), not
by inspection.  The toy is the emit's three-way unbox — `extsw` | `loadl` of a
payload cell | `sar` — joined at a block, which is the shape whose JOIN carries
`heap` on the strength of the `loadl` arm alone:

  * `toyUnboxInt` — every use after the join is integer arithmetic (`add %t8,
    24`, and `add %t8, %t20` with `%t20` an integer) → `%t8` is NOT a val temp;
  * `toyUnboxTag` — the SAME defun with ONE `and %t8, 7` added (the tag idiom,
    a VALUE use) → `%t8` IS a val temp.

The pair is self-checking: the second answer can only be `true` because the
`loadl` arm set `heap` in the first place, so a toy that stopped exercising the
join fails the FIRST guard rather than passing vacuously.  `Masks.ofCtx`
(Safepoints.lean:161-162) sets a name's `valTemps` bit iff SOME site of it has
`heap`, which is exactly `any` over the name's sites. -/

/-- The `heap` bit of EVERY site of `nm`, which is what `Masks.ofCtx` ORs into
`valTemps`.  `nm` is the name as `Vars.nameOf` holds it — WITHOUT the `%` a
message prints (`t8`, not `%t8`).  `none` when the defun does not define it. -/
def heapsOf (c : Ctx) (og : Origins) (nm : String) : Option (List Bool) :=
  Id.run do
    let mut out : List Bool := []
    for s in [0:c.vars.n] do
      if c.vars.nameOf.getD s "" == nm then out := (og.site.getD s Fact.bot).heap :: out
    return if out.isEmpty then none else some out

/-- Run one toy defun's text through the real pipeline. -/
def toyHeaps (src : String) (nm : String) : Option (List Bool) :=
  match parseSsa src with
  | .error _ => none
  | .ok p =>
    match p.funcs.toList with
    | [f] =>
      match Ctx.ofFunc word64Layout f with
      | .error _ => none
      | .ok c => heapsOf c (Origins.compute c) nm
    | _ => none

/-- Is `nm` a val temp of the toy — `some true` when some site kept `heap`. -/
def toyValTemp (src : String) (nm : String) : Option Bool :=
  match toyHeaps src nm with
  | some hs => some (hs.any (fun h => h))
  | none => none

/-- The emit's unbox shape, every use after the join an integer. -/
def toyUnboxInt : String :=
"function l $q_demo_useShape(l %a0) {
@start
	%f =l alloc8 40
	%f =l add %f, 24
	%s0 =l add %f, 0
	%s1 =l add %f, 8
	%lp =l sub %f, 24
	storel 0, %lp
	storel 0, %s0
	storel 0, %s1
	%fg =l add $rt_glob, 8
	%fp =l loadl %fg
	%fna =l sub %f, 16
	storel %fp, %fna
	storel %lp, %fg
	# (fallthrough)
@body
	%t0 =l loadl %s1
	%t1 =w and %t0, 7
	jnz %t1, @pfix, @pchk
@pchk
	%t2 =w ceqw %t1, 1
	jnz %t2, @pheap, @pzero
@pzero
	%t9 =w xor %t1, %t1
	%t8 =l extsw %t9
	jmp @pjoin
@pheap
	%t10 =l and %t0, -8
	%t11 =l add %t10, 0
	%t8 =l loadl %t11
	jmp @pjoin
@pfix
	%t8 =l sar %t0, 3
	jmp @pjoin
@pjoin
	%t20 =l add %t8, 24
	storel 1, %lp
	%c =l call $q_demo_alloc(l 0)
	%t21 =l add %t8, %t20
	%t22 =w ceql %t21, 0
	jnz %t22, @l1, @l2
@l1
	jmp @ret
@l2
	jmp @ret
@ret
	%fg =l add $rt_glob, 8
	%fna =l sub %f, 16
	%fp =l loadl %fna
	storel %fp, %fg
	ret 0
}"

/-- The same defun with ONE tag idiom added: `%t8` is read as a tagged word. -/
def toyUnboxTag : String :=
"function l $q_demo_useShape(l %a0) {
@start
	%f =l alloc8 40
	%f =l add %f, 24
	%s0 =l add %f, 0
	%s1 =l add %f, 8
	%lp =l sub %f, 24
	storel 0, %lp
	storel 0, %s0
	storel 0, %s1
	%fg =l add $rt_glob, 8
	%fp =l loadl %fg
	%fna =l sub %f, 16
	storel %fp, %fna
	storel %lp, %fg
	# (fallthrough)
@body
	%t0 =l loadl %s1
	%t1 =w and %t0, 7
	jnz %t1, @pfix, @pchk
@pchk
	%t2 =w ceqw %t1, 1
	jnz %t2, @pheap, @pzero
@pzero
	%t9 =w xor %t1, %t1
	%t8 =l extsw %t9
	jmp @pjoin
@pheap
	%t10 =l and %t0, -8
	%t11 =l add %t10, 0
	%t8 =l loadl %t11
	jmp @pjoin
@pfix
	%t8 =l sar %t0, 3
	jmp @pjoin
@pjoin
	%t20 =l add %t8, 24
	%t23 =w and %t8, 7
	storel 1, %lp
	%c =l call $q_demo_alloc(l 0)
	%t21 =l add %t8, %t20
	%t22 =w ceql %t21, 0
	jnz %t22, @l1, @l2
@l1
	jmp @ret
@l2
	jmp @ret
@ret
	%fg =l add $rt_glob, 8
	%fna =l sub %f, 16
	%fp =l loadl %fna
	storel %fp, %fg
	ret 0
}"

-- every use integer → the joined name is NOT a val temp
#guard toyValTemp toyUnboxInt "t8" == some false
-- one tag idiom → it IS (and the toy is not vacuous: the `loadl` arm set heap)
#guard toyValTemp toyUnboxTag "t8" == some true
-- the integer use that CARRIED the refinement: `%t20` is refined by the
-- propagation through `add %t8, %t20`, not by a seed of its own
#guard toyValTemp toyUnboxInt "t20" == some false

-- the CLASS SCOPING of the derivation edges, pinned at BUILD time (unit 9):
-- the non-add/sub arms record edges only for a word-class (`l`) destination,
-- because a `=d`/`=s`/`=w` result cannot be a pointer; `add`/`sub` stay
-- unscoped (they compute interior addresses for every class)
#guard binEdges (some "t16") "d" "div" (.tmp "t7") (.tmp "t15") == []
#guard binEdges (some "t16") "w" "mul" (.tmp "v") (.tmp "u") == []
#guard binEdges (some "t16") "l" "div" (.tmp "t7") (.tmp "t15") == [("t16", "t7"), ("t16", "t15")]
#guard binEdges (some "t16") "d" "add" (.tmp "t7") (.tmp "t15") == [("t16", "t7"), ("t16", "t15")]
#guard binEdges (some "p") "l" "or" (.tmp "v") (.con 0) == [("p", "v")]
#guard binEdges (some "p") "d" "or" (.tmp "v") (.con 0) == []

end Midcval
