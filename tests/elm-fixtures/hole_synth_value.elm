module HoleSynthValue exposing (main)

-- POSITIVE (HOLESYNTH U2) — THE FUNCTION-VALUE PATH (`TFun`'s second candidate).
--
-- The hole's target is `Int -> Cyc`. The LAMBDA candidate is tried first and
-- FAILS: its body would be a `Cyc`, whose only constructor takes another `Cyc`,
-- so no finite term exists (the same shape `hole_toodeep` refuses). The search
-- then tries the IN-SCOPE VALUES whose instantiated type unifies with the
-- target, and `mk : Int -> Cyc` does — so the term is the bare reference `mk`.
-- `apply` ignores it, so the program's value is `apply`'s own `0`, and the row
-- is honest about what it proves: the VALUE candidate is reachable, re-checked,
-- and rewritable — not that a non-terminating function was executed.
--
-- BEFORE (U1): `err type error at 41:11: a hole is not synthesized yet
-- (holesynth U2)`. AFTER: `apply mk` = `0`.
--
-- WOULD FAIL: a search that only knew constructors and lambdas (this positive
-- refuses with the depth error), one that applied the value to synthesized
-- arguments (the long-normal-form restriction: `mk` takes an Int this search
-- does not invent), or one that offered the enclosing clause's OWN name (`main`
-- is `Int` here, so the exclusion is invisible — the value candidate's naming
-- rule is what TestMain pins).


type Cyc
    = MkCyc Cyc


mk : Int -> Cyc
mk n =
    MkCyc (mk n)


apply : (Int -> Cyc) -> Int
apply f =
    0


main : Int
main =
    apply _
