# Osier examples

Programs that exercise a feature end to end, in the shapes the paper cites. Each
one compiles with the same checker the gate exercises and runs natively through
the QBE backend.

```sh
cd vendor/qbe && make                                   # once per checkout
tools/qbe/qbe-mk.sh examples/research/<dir>/<File>.elm \
    <Module>.main /tmp/<name>                           # elm -> .ssa -> qbe -> cc
/tmp/<name>/<Module> <Module>.main                      # the measured line
```

The oracle for a compile is the OUTPUT FILE, never the exit code:
`node osier-compiler/run.js <src.elm> /tmp/out.ssa` always exits 0 and writes
`err <msg>` for a rejection.

## What is here

- `research/` — the paper's examples and probes (`research/README.md` indexes the
  loose probes). Several of its directories are ALSO registered in
  `tests/elm-fixtures/run-elm-gate.sh` as compile-group-free rows, so the claim
  each one makes is pinned by the gate rather than asserted:
  - `research/staged-interp/` — the flagship staged interpreter, its typed twin,
    and the rank-2 positive (`stagedinterp*`, `stagedtyped*`, `rank2_flagship`).
  - `research/rank2-handler/` — the trout-shaped rank-2 handler
    (`rank2_handler`).
  - `research/links-staging/` — the trout Links record as staged text
    (`links_*`).
  - `research/router-staging/` — the route dispatch as staged text
    (`router_*`).
  - `research/given-alternative/` — the trout `Alternative` shape under A3's
    modular implicits (`given_alt`).
  - `research/given-codec/` — the I7 Tier-2 codec, where the dictionary the
    resolver passes IS the Tier-1 GADT value (`given_codec`), plus the design's
    parametric spelling that is refused today (`given_codec_parametric`).
  - `research/lenses/` — van Laarhoven's lens at the size the landed checker
    admits (the seven laws print, `compose` and a type-changing lens run)
    (`lens_example`; the dictionary cased inside the field now runs too —
    `lens_dict_case`, the projection-at-a-concrete-dictionary twin
    `lens_dict_proj`).
- `research/fsm/`, `research/dup-hunt/` and the loose `research/*.elm` probes are
  verified by hand and pinned indirectly by condensed gate fixtures; their
  `research/README.md` sections say which.

## The A3 examples in one line each

`research/given-alternative/` — a class (`Alt`), one `given` instance, and a
PARAMETRIC consumer `(given Alt a) -> List a -> a` resolved at its clause and
inserted at each call site. Prints `"7|none"`.

`research/given-codec/` — `Codec a` as a GADT (Tier 1, unchanged), `given
codecInt : Codec Int` whose VALUE is `CInt`, and concrete-constraint consumers
whose dictionary is that GADT value. Prints `"42|hi"`. The refused parametric
spelling is in the same directory with the reason it is refused.

The surface, the resolution rule (uniqueness per resolution, canonicity
abandoned, ambiguity admitted incomplete) and every measured boundary are in
`docs/implicits.md`.
