module IntArith exposing (main, fibAt)

-- SHAPE: intarith -- THE MECHANISM-TARGETED INSTRUMENT FOR S4-w U1, which
-- monoarith CANNOT be (measured, the S4-w plan's finding F1).
--
-- WHY monoarith DOES NOT SEE THIS UNIT.  monoarith's loop is POLYMORPHIC
-- (`fibPoly : number -> number`); its `n` is a TVar, so `isIntKnown` answers NO
-- at every hot site (`# mono: ... untyped=3869`) and the only converted sites
-- live in the once-run clone.  A raw-compare unit can therefore move monoarith
-- by ~0 however well it works, and reading that 0 as "the unit does not pay"
-- would be a statement about the instrument.
--
-- WHAT THIS IS: the SAME recursion with a MONOMORPHIC signature, so `n : Int`
-- is a fact the checker states (the defun monotype AND the per-binder map), and
-- every `n < 2` in the loop is a site the word arm can convert.  It is the
-- shape U1 is built for and nothing more: a win here says the conversion pays
-- on monomorphic Int compares, and says nothing about general code.
--
-- `fibAt` keeps a second frame in the measurement (the call edge), exactly as
-- monoarith's does, so the two instruments differ ONLY in the signature.
--
-- NOT IN THE GATE: this file is a bench, not a fixture.  It is compiled on
-- demand by the measurement recipe (node run.js -> vendor/qbe/qbe -> cc) and
-- its answer is checked once by hand (fib 28 = 317811, the same value
-- monoarith's `main` prints).


fib : Int -> Int
fib n =
    if n < 2 then
        n

    else
        fib (n - 1) + fib (n - 2)


fibAt : Int -> Int
fibAt n =
    fib n


main : Int
main =
    fibAt 28
