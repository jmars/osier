# The I7 Tier-2 codec: the dictionary IS the Tier-1 GADT value

`docs/TODOS.md` group I, I7 says the encode/decode classes are implicits' canonical
customer, and that Tier 2 is not a detour:

> TIER 2 (= A3): … **the dictionary the resolver passes IS the Tier-1 GADT value**,
> so Tier 1 is A3's instance vocabulary, not a detour.

This directory is that sentence as a running program — and the one spelling of it
that is refused today, kept beside it as a reproducer with a gate row.

## `GivenCodec.elm` — the shape that compiles and runs

- **Tier 1, unchanged**: `Codec a` is a GADT whose constructors are the codecs
  (`CInt : Codec Int`, `CStr : Codec String`); `decodeWith`/`encodeWith` take a
  codec as an ORDINARY argument and case over it. Every existing Tier-1 program
  keeps working: A3 adds a table, not a type.
- **The instances ARE the GADT values**: `given codecInt : Codec Int` with
  `codecInt = CInt`, and `given codecStr : Codec String` with `codecStr = CStr`.
  There is no wrapper record — the value a call site receives is the codec
  itself, so Tier 2 costs nothing at run time over Tier 1.
- **The consumers name a CONCRETE index**:
  `decodeInt : (given Codec Int) -> String -> Maybe Int`,
  `encodeInt`, `encodeStr`. Two instances of one class coexist without ambiguity
  precisely because each constraint is concrete: exactly one candidate unifies.

`GivenCodec.main` prints, verbatim:

```
"42|hi"
```

`42` is the round trip (`decodeInt "42"` → `Just 42` → `encodeInt` → `"42"`), `hi`
is the string codec. The gate row `given_codec` pins that line
(`tests/elm-fixtures/expected/given_codec.txt`).

**The insertion is in the artifact.** The emitted `main` calls
`$q_GivenCodec_x2ecodecInt()` twice (once for `decodeInt`, once for `encodeInt`)
and `$q_GivenCodec_x2ecodecStr()` for `encodeStr`, and passes each as the callee's
FIRST argument — e.g. the last call in `main` is
`tcall l $q_GivenCodec_x2eencodeInt(l %t92, l %t93)`, dictionary then payload. No
dispatch, no dictionary walking, no new runtime construct.

## `GivenCodecParametric.elm` — the design's spelling, REFUSED

The design sentence is "a `(given Codec a) -> String -> Maybe a` consumer,
resolved to the Tier-1 GADT codec". Written that way, the checker refuses it:

```
err type error at 43:10: no instance for GivenCodecParametric.Codec a matches GivenCodecParametric.codecInt : GivenCodecParametric.Codec Int
```

The cause is **rigidity, not a missing instance**: `a` sits at a direct index
position of the GADT `Codec`, so `Env.gadtIndexVars`
(`osier-compiler/src/Type/Env.elm:672-705`) puts it in the signature's rigid set,
and a constraint over a rigid variable has no candidate to unify with — a
signature that promises to keep `a` abstract cannot be handed `codecInt : Codec
Int`. The message's tail quotes the near-miss candidate, which is why it reads
like a type mismatch; it is a rigidity refusal.

This is the sound direction (refusing beats guessing) and it is the next step the
Tier-2 story needs: a named refusal would want rigidity detection, and a
*resolvable* one would want the index treated as a metavariable at the
constraint — a checker design question, not an example's. The gate row
`given_codec_parametric` pins the refusal, so the row goes RED the day the gap
closes. (The compiler-level record of the same gap is A3 U2's out-of-scope item 4;
the reader-facing summary is `docs/implicits.md` §5.2.)

## Build and run

```sh
cd vendor/qbe && make                     # once per checkout
tools/qbe/qbe-mk.sh examples/research/given-codec/GivenCodec.elm \
    GivenCodec.main /tmp/givencodec       # elm -> .ssa -> qbe -> cc
/tmp/givencodec/GivenCodec GivenCodec.main

# the refusal (an "err …" payload is the oracle, not the exit code):
node osier-compiler/run.js examples/research/given-codec/GivenCodecParametric.elm /tmp/p.ssa
cat /tmp/p.ssa
```

Or through the gate (from the repo root): `tests/elm-fixtures/run-elm-gate.sh`
(the `given_codec` and `given_codec_parametric` rows register no compile group, so
the corpus artifact set does not move).
