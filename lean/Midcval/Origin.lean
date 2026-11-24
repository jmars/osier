/-
midcval — Origin: the value facts computed from the text — a ROOTING half
(`heap`), a TAG-SET half (`tag`) and an IS-THE-POINTER half (`ptr`) — per
definition site and per slot.

SCOPE.  One forward MAY analysis per defun, keyed by the DEFINITION SITES
`Cfg.Vars` numbers.  A fact is three independent fields:

  heap : Bool   may this word be (or be DERIVED FROM) a TAGGED HEAP POINTER?
                Joins by `||`.  This is R1a's and R3's predicate ("may be
                heap-derived", plan §2 D1/D2): a masked interior pointer
                `%t10 = and %t0, -8` KEEPS `heap` — it is scan-safe but goes
                STALE across a collection, so R1a firing on it is correct.
  tag  : Nat    the SET of possible low-three-bit tags, as an 8-bit mask.
                Joins by `|||`.
  ptr  : Bool   IS this word the TAGGED POINTER ITSELF (not a derivative)?
                Joins by `||`.  This is R2's second predicate half: only a
                word that IS the pointer may carry tag 1 and be followed.
                An interior address (`%c = add %v, 8`) is `heap` but NOT
                `ptr`, which is the case the collector misreads — `%c - 1`
                is not a header (runtime.mid:8822-8824, MEASURED).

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

WHY `heap`, `tag` AND `ptr` ARE SEPARATE.  Taken alone, the mask predicate
"neither 1 nor 7 possible" UNSAFE-flags every stored Value, because a heap
Value's own word HAS tag 1 — that is the tag the collector follows, correctly.
So R2's safe-ness is `ptr || (tag ∩ {1,7} = ∅)`: a GENUINE pointer is safe (the
scan follows it, and that is the relocation the program needs), an immediate is
safe (the scan skips it), and anything else is the C1 class.  `heap` is NOT
that predicate and must not be used as one: it is "may be derived from", and
every interior address a Value's arithmetic produces keeps it.  This is the
plan's D1 predicate repaired by the contract R2 already encoded (`a VAL or the
constant 0`), and it is what makes the tag lattice sharpen R2 instead of
refuting it.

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
deny-by-default.  All three fields are MAY analyses: the join is `||` / `|||`. -/
structure Fact where
  heap : Bool
  tag : Nat
  ptr : Bool
  deriving Repr, Inhabited, BEq

def Fact.bot : Fact := { heap := false, tag := 0, ptr := false }

def Fact.top : Fact := { heap := true, tag := 0xFF, ptr := true }

def Fact.join (a b : Fact) : Fact :=
  { heap := a.heap || b.heap, tag := a.tag ||| b.tag, ptr := a.ptr || b.ptr }

/-- A `q_*` call result (a Value): it may be a heap pointer, its word's tag is
the one the collector follows, and it IS that pointer (the scan's follow is the
relocation the program needs). -/
def Fact.val : Fact := { heap := true, tag := (1 : Nat) <<< 1, ptr := true }

/-- A computed word whose tag the text does not determine. -/
def Fact.word : Fact := { heap := false, tag := 0xFF, ptr := false }

/-- A proven address (a frame slot, a raw block): not heap-derived, tag unknown
from the text (an 8-aligned address has tag 0 in practice, but the text does
not say so — deny by default), and NOT a tagged pointer. -/
def Fact.addr : Fact := { heap := false, tag := 0xFF, ptr := false }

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
  | .con n => { heap := false, tag := tagOfConst n, ptr := false }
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
    if n >= 3 then { heap := fa.heap, tag := (1 : Nat) <<< 0, ptr := false }
    else { heap := fa.heap, tag := 0xFF, ptr := false }
  | _ => { heap := fa.heap, tag := 0xFF, ptr := false }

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
        { heap := false, tag := (1 : Nat) <<< 0, ptr := false }
      else if op == "and" then
        -- `and x, C`: a constant whose low three bits are SET extracts an
        -- IMMEDIATE (the result is below 8), so it cannot be a heap pointer;
        -- with C's low bits clear the result may still be one (`and %t0, -8` is
        -- the payload address, which R1a must still see as heap-derived).
        let keep := match b with
          | .con n => (n % 8).toNat == 0
          | _ => true
        { heap := (fa.heap || fb.heap) && keep, tag := tagSetOp op fa.tag fb.tag,
          ptr := false }
      else if op == "or" || op == "xor" || op == "add" || op == "sub" then
        { heap := fa.heap || fb.heap, tag := tagSetOp op fa.tag fb.tag, ptr := false }
      else if op == "shl" then shlFact op a b fa fb
      else Fact.word
    if c.slots.contains d then some Fact.addr
    else if frameTemps.contains d then some Fact.addr
    else some f
  | .cmp (some _) _ _ _ _ =>
    -- a comparison yields 0 or 1: tag 0 or tag 1, never a heap pointer
    some { heap := false, tag := ((1 : Nat) <<< 0) ||| ((1 : Nat) <<< 1), ptr := false }
  | .unary (some d) _ op a =>
    let fa := factOfArg c.vars rd site a
    if frameTemps.contains d then some Fact.addr
    else if op == "extsw" || op == "extuw" then
      -- an extension keeps the low bits (and so the tag SET) but does not
      -- establish that the word IS the pointer: a 32-bit truncation of a
      -- pointer above 2^31 is a different word, so `ptr` is not carried
      some { heap := fa.heap, tag := fa.tag, ptr := false }
    else some Fact.word
  | .load (some d) _ op a =>
    if frameTemps.contains d then some Fact.addr
    else if op == "loadl" then
      match slotOf c.slots a with
      | some k => some (slots.getD k Fact.top)
      | none =>
        match a with
        | .sym _ => some Fact.addr
        | .tmp x => if frameTemps.contains x then some Fact.addr else some Fact.top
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

/-- The slot writes an instruction performs, with the fact written. -/
@[inline] def factOfStores (c : Ctx) (rd : Std.HashMap Nat Nat) (site : Array Fact)
    (slots : Std.HashMap Nat Fact) (i : Inst) : List (Nat × Fact) :=
  match i with
  | .store _ v addr => (slotOf c.slots addr).map (fun k => (k, factOfArg c.vars rd site v)) |>.toList
  | .blit src dst n =>
    -- `blit %s<k>, %s<j>, 8` copies slot k's CONTENT into slot j, so the fact
    -- written is the SOURCE SLOT's, not the source address temp's.
    let f := match slotOf c.slots src with
      | some k => slots.getD k Fact.top
      | none => factOfArg c.vars rd site src
    (slotSpan c.slots dst (n.toNat / 8)).map (fun k => (k, f))
  | _ => []

/-! ## 5. The fixpoint -/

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
    -- A PARAM is defined at entry and the text says nothing about it: its
    -- site starts at TOP, not bottom (bottom would claim "no tag possible" and
    -- silently make every use of a param scan-safe).
    for (_, m) in c.vars.paramMask.toList do
      let mut mm := m
      while mm != 0 do
        let i := (firstBit mm).getD 0
        mm := mm - (mm &&& ((1 : Nat) <<< i))
        site := site.set! i Fact.top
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
    return { site, slot := slots, converged, passes := pass }

/-! ## 6. The exhaustive check of the tag transfer (plan §3 S2)

The exactness claims in this file's header are CHECKED, not inspected: for every
op in {and, or, xor, add, sub} and every pair of concrete tags (a, b) in 0..7,
the mask `tagSetOp` computes for two SINGLETON masks {a}, {b} must be exactly
`{ (a op b) & 7 }`.  That is 5 x 64 = 320 cases.  `tagTransferOK` is a Bool so
the check is one expression; `#guard` fails the BUILD if it is false (a printed
number nobody reads is not a gate).
-/

/-- For every op and every pair of concrete tags, the transfer's result equals
the singleton set of the concrete result. -/
def tagTransferOK : Bool :=
  ["and", "or", "xor", "add", "sub"].all (fun op =>
    (List.range 8).all (fun a =>
      (List.range 8).all (fun b =>
        tagSetOp op ((1 : Nat) <<< a) ((1 : Nat) <<< b) == ((1 : Nat) <<< tagPair op a b))))

#guard tagTransferOK

#eval do
  let ops := ["and", "or", "xor", "add", "sub"]
  let mut n := 0
  for op in ops do
    for a in [0:8] do
      for b in [0:8] do
        let got := tagSetOp op ((1 : Nat) <<< a) ((1 : Nat) <<< b)
        let want : Nat := (1 : Nat) <<< tagPair op a b
        if got != want then
          IO.println s!"TAG-TRANSFER MISMATCH {op} {a} {b}: got {got}, want {want}"
        n := n + 1
  IO.println s!"TAG-TRANSFER EXHAUSTIVE: {n} cases (5 ops x 64 tag pairs), all exact"

end Midcval
