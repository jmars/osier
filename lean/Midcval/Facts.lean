/-
midcval — Facts: the `.facts` exporter that feeds the Datalog (Soufflé) phase.

SCOPE.  This module REUSES `Ssa`'s parser — the same `Program` the invariants
run on, so a fact can never be derived from a line the validator read
differently — and writes the program as a relation set in Soufflé's tab-
separated `.facts` shape:

    instr(f, b, pc, op, dst, o1, o2)      one row per instruction, PLUS the
                                          block's terminator as a row whose op is
                                          `jmp`/`jnz`/`ret`/`hlt`/`fall` (so the
                                          CFG is derivable from `instr` alone and
                                          a `fall` row carries the next block's
                                          label, resolved here from the text
                                          order, in `o1`)
    slot_write(f, b, pc, slot, clr, temp) one row per frame slot a store/blit
                                          covers; `clr`=1 when the stored word is
                                          the constant 0, `temp` is the stored
                                          temp ("" for a constant)
    call_may_collect(f, b, pc, callee)    every `call` (NOT `tcall`: the U-P3
                                          pass's own conservative set is every
                                          Call — see `Lower.elm`'s CONSERVATIVE
                                          SET note — and a tcall is not a site
                                          there because the frame is unlinked
                                          before the jump)
    heap_derived(f, t)                    a temp that MAY hold a tagged heap
                                          pointer: the closure of call and load
                                          results through the copy/arithmetic
                                          instructions.  A ROW ANNOTATION, never
                                          a filter (a wrong annotation can label
                                          a row, it cannot hide one)
    live_bump(f, b, pc, lvl)              `storel <lvl>, %lp`: the header's live
                                          word — the scanned prefix — as the text
                                          states it

THE FRAME IS THE VALIDATOR'S (`Ssa.classify` + `Cfg`): a defun whose frame is
`pooled`/`unknown` is REFUSED here exactly as it is in `Main.lean`, so the
Datalog phase cannot run over a shape the validator declines to judge.

The `live_bump` relation is the one the brief's four do not name: the header's
live word is not one of the frame's value slots, and folding it into
`slot_write` would make a row mean two things.
-/
import Std
import Midcval.Cfg

namespace Midcval

/-- A `.facts` file: its name and its text. -/
structure FactsFile where
  name : String
  text : String

/-- Render an argument as the text spells it, without the sigil ambiguity the
parser resolved: a constant prints as its decimal, a temp as its name, a symbol
as its name. -/
def argText : Arg → String
  | .con n => toString n
  | .tmp t => t
  | .sym s => s

def tempText : Arg → String
  | .tmp t => t
  | _ => ""

/-- The mnemonic column. -/
def opText : Inst → String
  | .bin _ _ op _ _ => op
  | .cmp _ _ op _ _ => op
  | .load _ _ op _ => op
  | .unary _ _ op _ => op
  | .store st _ _ => st
  | .blit _ _ _ => "blit"
  | .call _ _ _ _ => "call"
  | .tcall _ _ _ => "tcall"
  | .alloc _ _ => "alloc8"
  | .cmt _ => "cmt"

/-- The `(dst, o1, o2)` columns of one instruction, as far as each carries
operands: a call's `o1` is its callee and `o2` empty (the arguments are not a
slot fact; `slot_write` carries the ones that matter). -/
def instCols : Inst → String × String × String
  | .bin d _ _ a b => (d.getD "", argText a, argText b)
  | .cmp d _ _ a b => (d.getD "", argText a, argText b)
  | .load d _ _ a => (d.getD "", argText a, "")
  | .unary d _ _ a => (d.getD "", argText a, "")
  | .store _ v addr => ("", argText v, argText addr)
  | .blit src dst n => ("", argText src, argText dst ++ " " ++ toString n)
  | .call d _ t _ => (d.getD "", argText t, "")
  | .tcall _ t _ => ("", argText t, "")
  | .alloc d n => (d, toString n, "")
  | .cmt s => ("", s.replace "\t" " ", "")

/-- A defun's `heap_derived` temps: the closure of call and load results through
the copying/deriving instructions.  MEANT AS A MAY: it over-approximates (a
`q_Rt_x2egcNumOut` result is an integer, and is labelled a value here), which is
the sound direction for an annotation and the reason it annotates a row instead
of selecting one. -/
def heapDerived (f : Func) : Std.HashSet String := Id.run do
  let all := f.blocks.foldl (fun acc b => acc.push b) (#[] : Array Block)
  let mut s : Std.HashSet String := {}
  for b in all do
    for i in b.body do
      match i with
      | .call (some d) ret _ _ => if isBaseTy ret then s := s.insert d
      | .load (some d) _ _ _ => s := s.insert d
      | _ => pure ()
  -- the derivation closure; a defun's instruction count bounds the rounds
  let mut rounds := 0
  let mut moved := true
  while moved && rounds < 8 do
    moved := false
    rounds := rounds + 1
    for b in all do
      for i in b.body do
        let (d, a, bb) := instCols i
        if d != "" && (s.contains a || s.contains bb) then
          match i with
          | .bin _ _ _ _ _ | .unary _ _ _ _ =>
            if !s.contains d then
              s := s.insert d
              moved := true
          | _ => pure ()
  return s

/-- The whole program's facts. -/
def programFacts (p : Program) (layout : Layout) : Except String (Array FactsFile) := do
  let mut fb : Array String := #[]
  let mut sb : Array String := #[]
  let mut cb : Array String := #[]
  let mut hb : Array String := #[]
  let mut lb : Array String := #[]
  for f in p.funcs do
    let c ← Ctx.ofFunc layout f
    if c.frame.kind == .pooled || c.frame.kind == .unknown then
      throw s!"{f.name}: unrecognized frame shape ({repr c.frame.kind})"
    let nblocks := f.blocks.size
    for bi in [0:nblocks] do
      let b := f.blocks.getD bi Cfg.emptyBlock
      let n := b.body.size
      for pc in [0:n] do
        let i := b.body.getD pc (.cmt "")
        let (d, o1, o2) := instCols i
        fb := fb.push s!"{f.name}\t{b.label}\t{pc}\t{opText i}\t{d}\t{o1}\t{o2}"
        -- the slot writes: every frame slot the store's WIDTH covers
        match i with
        | .store op v addr =>
          let w := storeWidth op
          for k in overlapSlots layout.slotStride c.slots addr w do
            let clr := match v with | .con 0 => 1 | _ => 0
            sb := sb.push s!"{f.name}\t{b.label}\t{pc}\t{k}\t{clr}\t{tempText v}"
        | .blit src dst nn =>
          let w := if nn < 0 then 0 else nn.toNat
          for k in overlapSlots layout.slotStride c.slots dst w do
            sb := sb.push s!"{f.name}\t{b.label}\t{pc}\t{k}\t0\t{tempText src}"
        | _ => pure ()
        -- the header's live word and the safepoint set
        match i with
        | .store "storel" (.con lv) (.tmp "lp") =>
          if lv >= 0 then lb := lb.push s!"{f.name}\t{b.label}\t{pc}\t{lv}"
        | .call _ _ (.sym s) _ =>
          cb := cb.push s!"{f.name}\t{b.label}\t{pc}\t{s}"
        | _ => pure ()
      -- THE TERMINATOR, as one more row at pc = n (the block's last index)
      let (top, t1, t2) : String × String × String :=
        match b.jump with
        | .jmp l => ("jmp", l, "")
        | .jnz _ t e => ("jnz", t, e)
        | .ret _ => ("ret", "", "")
        | .hlt => ("hlt", "", "")
        | .fall =>
          -- the printer writes no jump; the successor is the NEXT block in text
          let nx := if bi + 1 < nblocks then (f.blocks.getD (bi + 1) Cfg.emptyBlock).label else ""
          ("fall", nx, "")
      fb := fb.push s!"{f.name}\t{b.label}\t{n}\t{top}\t\t{t1}\t{t2}"
    for t in (heapDerived f).toList do
      hb := hb.push s!"{f.name}\t{t}"
  return #[{ name := "instr", text := String.intercalate "\n" fb.toList ++ "\n" },
            { name := "slot_write", text := String.intercalate "\n" sb.toList ++ "\n" },
            { name := "call_may_collect", text := String.intercalate "\n" cb.toList ++ "\n" },
            { name := "heap_derived", text := String.intercalate "\n" hb.toList ++ "\n" },
            { name := "live_bump", text := String.intercalate "\n" lb.toList ++ "\n" }]

end Midcval
