module HoleRigid exposing (main)

-- NEGATIVE (HOLESYNTH U2) — A RIGID TARGET IS REFUSED BY NAME (plan §7-ii).
--
-- `f : type a. a -> a` SKOLEMIZES `a` for the body's check
-- (`Env.instantiatePartial`): the result the body is checked against is a RIGID
-- variable, and the unifier may never bind a skolem. The hole's variable is
-- unified with it, so at the clause's end the zonked target IS that rigid
-- variable, and `Synth.blockOf` classifies it `RigidTarget`: the refusal names
-- it rather than letting the search propose a term that would specialize `a`.
--
-- BEFORE (U1): `err type error at 6:5: a hole is not synthesized yet
-- (holesynth U2)`. AFTER: `cannot synthesize a term at the rigid type variable
-- a`, at the hole's own range.
--
-- WOULD FAIL: a search that bound the rigid variable (it would answer `0` or
-- `x` and ACCEPT a program that is `a -> a` for a fixed `a` — the unsoundness
-- §7-ii exists for), or one that reported the unifier's plain "type variable a
-- is rigid" without saying the hole is the subject.


f : type a. a -> a
f x =
    _
