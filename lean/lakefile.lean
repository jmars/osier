import Lake
open Lake DSL

package rowgadt

/-- The λρG row-algebra library: RowGadt (H1 + H2), RowGadtEscape (the two
escape obligations, imports RowGadt) and Update (the update theorem, imports
RowGadt). Typing/TypingStore are the constraint-based typing skeleton and its
store discipline; Preserve is the preservation arm; Staging is `Code τ` +
quote/splice and the escape discipline (imports Typing + TypingStore); Residual
is the target-typing arm — the residual translation and residual soundness
(imports Staging); CodeExpr is the target CODE DATATYPE — `CodeExpr : Ty → Type`,
the total residual and its soundness (imports Residual); Emit is the EMITTED TEXT —
`emit`, the composed text of a residual and its determinism (imports CodeExpr). -/
@[default_target]
lean_lib RowGadtLib where
  roots := #[`RowGadt, `RowGadtEscape, `Update, `Typing, `TypingStore, `Preserve, `Staging,
    `Residual, `CodeExpr, `Emit]

/-- The mid-c .ssa translation validator (plan handoff-midc-validator-plan §4):
`Abi` is the frame ABI + value-origin axiom set, `Ssa` the text parser,
`Cfg`/`Liveness`/`Origin`/`Registry` the analyses, `Checks`/`Safepoints` the
invariants R1/R2/R5/R6/R3/R7, `Main` the executable, `Soundness` the theorems
that never run.  NO dependencies: `lake-manifest.json`'s `packages: []` is part of
ARTIFACT.md's `lake build` reproducibility. -/
lean_lib MidcvalLib where
  roots := #[`Midcval.Abi, `Midcval.Ssa, `Midcval.Cfg, `Midcval.Liveness,
    `Midcval.Facts,
    `Midcval.Origin, `Midcval.Flow, `Midcval.Registry, `Midcval.Checks,
    `Midcval.Safepoints, `Midcval.Soundness]

/-- `lake exe midcval <file.ssa>`: the .ssa translation validator. -/
lean_exe midcval where
  root := `Midcval.Main
