/-
midcval — Main: the executable.  `lake exe midcval <file.ssa>`.

SCOPE.  Read the file, parse it, run the invariants, report.  Exit 0 = PASS,
1 = violations, 2 = REFUSED (unparseable, an unrecognized frame shape, or an
analysis that did not converge — FAIL CLOSED, never an accept on a shape this
validator does not understand).

THE REPORT SHAPE is a contract with `tools/midcval/run-corpus.sh` (whose README
states it on the harness side), so it is stated here too:

    R1 <defun> @<block> [<instr>]: <what> [sub: <R1a|R1b>]    <- one per violation
    R1 <count>                                                <- one summary per
    R2 <count>                                                   invariant
    ...
    PASS | FAIL <n> | REFUSED <reason>                        <- the last line

and the exit code agrees with the last line.  The summary lines are what the
harness PREFERS ("the summary line wins over counting violation lines"), and
they are emitted because unit 1 emitted a single combined counts line that the
harness's two-field parser ignored — the delta is recorded on the unit's node.

STATUS.  This is the ONLY part of the library that runs.  `Soundness.lean`'s
theorems never do.  The report is deterministic: violations are sorted by
(defun, block, instruction index) before they are printed, so two runs on one
input are byte-identical (the plan's S6 stability requirement).
-/

import Std
import Midcval.Checks
import Midcval.Safepoints
import Midcval.Registry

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
  | "R1" => 0 | "R1b" => 1 | "R2" => 2 | "R3" => 3 | "R5" => 4 | "R6" => 5 | _ => 6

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

/-- The invariants whose SUMMARY line the harness reads.  R7 is absent on
purpose: R7 produces WARNINGS, not violations, and a `R7 <n>` summary line
would make the harness count them as violations and exit 1 on a clean file. -/
def summaryInvs : List String := ["R1", "R2", "R3", "R5", "R6"]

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
          let fl := Flow.compute c og
          let pushed := Pushed.compute c
          if !c.vars.relConverged then
            -- the FIRST analysis, and the one whose truncation would corrupt
            -- every later one (a dropped relevance bit removes a use's sites)
            r := { r with refused := some s!"{f.name}: relevance did not converge" }
          else if !lv.converged then
            r := { r with refused := some s!"{f.name}: liveness did not converge" }
          else if !og.converged then
            r := { r with refused := some s!"{f.name}: origin did not converge" }
          else if !fl.converged then
            r := { r with refused := some s!"{f.name}: flow did not converge" }
          else if !pushed.converged then
            r := { r with refused := some s!"{f.name}: registry did not converge" }
          else
            let m := Masks.ofCtx c og
            let (r3, w) := checkR3R7 calls mc c lv og m pushed
            r := r.add (checkR5 c) |>.add (checkR1R2 calls mc c lv og m fl) |>.add r3
              |>.add (checkR6 c)
            r := { r with warnings := r.warnings ++ w }
    -- the counts are taken ONCE here: counting them from the caller made the
    -- caller touch the (large) violation list repeatedly
    let vs := sortViolations r.violations
    let count (inv : String) : Nat := vs.countP (fun v => v.inv == inv)
    let cs := summaryInvs.map (fun inv => (inv, count inv))
    return { r with violations := vs, counts := cs }

def summarise (r : Report) (ms : Nat) (quiet : Bool) : IO Unit := do
  unless quiet do
    for v in r.violations do
      IO.println s!"{v.render}"
  -- one two-field line per invariant: the harness's summary shape
  for (inv, n) in r.counts do
    IO.println s!"{inv} {n}"
  -- the human line: the R1 split and the warning count, deliberately NOT in
  -- the harness's `R<k> <count>` shape (a "R1a <count>" first field does not
  -- match its `R[0-9]+` test, so it is ignored rather than misread)
  let sub (s : String) : Nat := r.violations.countP (fun v => v.sub == s)
  IO.println s!"  R1a {sub "R1a"}  R1b {sub "R1b"}  R7w {r.warnings.length} warning(s)"
  unless quiet do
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
