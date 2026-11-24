/-
midcval — Main: the executable.  `lake exe midcval <file.ssa>`.

SCOPE.  Read the file, parse it, run the invariants, report.  Exit 0 = PASS,
1 = violations, 2 = REFUSED (unparseable, an unrecognized frame shape, or an
analysis that did not converge — FAIL CLOSED, never an accept on a shape this
validator does not understand).

STATUS.  This is the ONLY part of the library that runs.  `Soundness.lean`'s
theorems never do.  The report is deterministic: violations are sorted by
(defun, block, instruction index) before they are printed, so two runs on one
input are byte-identical (the plan's S6 stability requirement).
-/

import Std
import Midcval.Checks
import Midcval.Safepoints

namespace Midcval

structure Report where
  violations : List Violation := []
  warnings : List String := []
  refused : Option String := none
  funcs : Nat := 0
  insts : Nat := 0
  counts : List (String × Nat) := []

/-- Prepend, never append: appending per defun is O(defuns x violations), which
on the seed (61k rows over 5.8k defuns) was 38 s of the run. -/
def Report.add (r : Report) (vs : List Violation) : Report :=
  { r with violations := vs ++ r.violations }

def invOrder (inv : String) : Nat :=
  match inv with
  | "R1a" => 0 | "R1b" => 1 | "R2" => 2 | "R3" => 3 | "R5" => 4 | _ => 5

def sortViolations (vs : List Violation) : List Violation :=
  vs.mergeSort (fun a b =>
    match compare a.loc.func b.loc.func with
    | .lt => true
    | .gt => false
    | .eq =>
      match compare a.loc.block b.loc.block with
      | .lt => true
      | .gt => false
      | .eq => a.loc.idx < b.loc.idx || (a.loc.idx == b.loc.idx && invOrder a.inv < invOrder b.inv))

def analyse (p : Program) : Report :=
  Id.run do
    let calls := Calls.build p
    let mc := mayCollectSet p calls
    let mut r : Report := {}
    r := { r with funcs := p.funcs.size }
    for f in p.funcs do
      r := { r with insts := r.insts + f.blocks.foldl (fun a b => a + b.body.size) 0 }
      match Ctx.ofFunc f with
      | .error e => r := { r with refused := some s!"{f.name}: {e}" }
      | .ok c =>
        if c.frame.kind == .pooled || c.frame.kind == .unknown then
          r := { r with refused := some s!"{f.name}: unrecognized frame shape ({repr c.frame.kind})" }
        else
          let lv := Live.compute c
          let og := Origins.compute c
          if !lv.converged then
            r := { r with refused := some s!"{f.name}: liveness did not converge" }
          else if !og.converged then
            r := { r with refused := some s!"{f.name}: origin did not converge" }
          else
            let m := Masks.ofCtx c og
            let (r3, w) := checkR3R7 calls mc c lv og m
            r := r.add (checkR5 c) |>.add (checkR1R2 calls mc c lv og m) |>.add r3
            r := { r with warnings := r.warnings ++ w }
    -- the counts are taken ONCE here: counting them from the caller made the
    -- caller touch the (large) violation list repeatedly
    let vs := sortViolations r.violations
    let count (inv : String) : Nat := vs.countP (fun v => v.inv == inv)
    let cs := ["R1a", "R1b", "R2", "R3", "R5"].map (fun inv => (inv, count inv))
    return { r with violations := vs, counts := cs }

def summarise (r : Report) (ms : Nat) (quiet : Bool) : IO Unit := do
  unless quiet do
    for v in r.violations do
      IO.println s!"{v.render}"
  IO.println (String.intercalate "  " (r.counts.map (fun p => s!"{p.1} {p.2}")))
  IO.println s!"R7 {r.warnings.length} warning(s)"
  for w in r.warnings do
    IO.println s!"  {w}"
  IO.println s!"{r.funcs} defuns, {r.insts} instructions, {ms} ms"

def run (path : String) (quiet : Bool) : IO UInt32 := do
  let t0 ← IO.monoMsNow
  let src ← IO.FS.readFile path
  let t1 ← IO.monoMsNow
  match parseSsa src with
  | .error e =>
    IO.println s!"REFUSED {e}"
    return 2
  | .ok p =>
    let t2 ← IO.monoMsNow
    let r := analyse p
    match r.refused with
    | some why =>
      IO.println s!"REFUSED {why}"
      return 2
    | none =>
      summarise r (t2 - t1) quiet
      let t4 ← IO.monoMsNow
      IO.println s!"read {t1 - t0} ms, parse {t2 - t1} ms, whole run {t4 - t0} ms"
      if r.violations.isEmpty then
        IO.println "PASS"
        return 0
      else
        IO.println s!"FAIL {r.violations.length}"
        return 1

end Midcval

def main (args : List String) : IO UInt32 := do
  match args with
  | [path] => Midcval.run path false
  | ["--quiet", path] => Midcval.run path true
  | _ =>
    IO.println "usage: midcval [--quiet] <file.ssa>"
    return 2
