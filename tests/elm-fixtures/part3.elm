module Part3 exposing (main)

-- (apply-dispatch U5a) THE STATIC PARTIAL, four shapes in one program.
--
-- `add3` is a 3-arity top-level defun and every `add3 x` / `add3 x y` below is a
-- site where the APPLY MACHINERY is asked for fewer arguments than the callee
-- takes — `gref_under` in the census.  Lower now builds the resulting closure
-- cell directly (`Rt.applyStatic`) instead of walking the generic ladder, so
-- this fixture is the value-level oracle for that seat on all four of its
-- paths: TAIL (`s1 = add3 1`), NON-TAIL (`p = add3 8` in a let), a partial
-- passed AS AN ARGUMENT (`apply2 (add3 1) 7 8`), and TWO captures (`s2 = add3 4 5`).
-- `keep` then holds 300 partials ACROSS collections — a kind-6 cell's capture
-- block is GC-scanned, and a hand-built one that is not is a silent wrong
-- answer, not a crash.

add3 a b c =
    a * 100 + b * 10 + c


s1 =
    add3 1


s2 =
    add3 4 5


mk i =
    add3 i


apply2 f x y =
    f x y


applyTo f x =
    f x


keep n =
    List.map mk (List.range 1 n)


main =
    let
        p =
            add3 8

        surviving =
            List.foldl (\f acc -> acc + (f 0 0)) 0 (keep 300)

        transient =
            List.foldl (\i acc -> acc + ((mk i) 0 0)) 0 (List.range 1 2000)
    in
    (s1 2 3)
        + (apply2 s1 2 3)
        + (applyTo s2 6)
        + (apply2 (add3 1) 7 8)
        + (p 9 0)
        + surviving
        + transient
