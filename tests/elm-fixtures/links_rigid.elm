module LinksRigid exposing (main)

-- NEGATIVE (LINKS-VIA-STAGING U1, N5) — A GENERIC WALK CANNOT CONSUME ITS
-- PAYLOAD, so the walk is written per CONCRETE index.
--
-- The tempting shape is ONE generic builder: `type a. Desc a -> a -> String`,
-- case the description, render the payload.  It cannot be written: the
-- signature's `a` is rigid, and a branch that USES the payload value at a
-- concrete type (`String.fromInt v` in the `DInt` branch, `"/" ++ v` in the
-- `DStr` branch) asks the checker to narrow `a`, which a signature-bound
-- variable refuses.  (MEASURED on this tree: the refusal names the branch's
-- concrete type, and it is the same wall `LinksDsl.link` had to give way to —
-- that function takes its payload ALREADY RENDERED as a String.)
--
-- So the generator's field bodies are per-branch values at CONCRETE payload
-- indices (`LinksGen.intLink : Code {} (String -> Int -> String)`,
-- `strLink : Code {} (String -> String -> String)`), which is why the route
-- list's `Alt` carries a concrete `Desc Int` / `Desc String` per branch.  This
-- row pins the wall so nobody re-litigates it by writing the generic walk again.
--
-- WHAT THIS ROW DOES *NOT* SAY, measured so the record is honest: the
-- Code-CONTEXT half of the same idea is ACCEPTED — `seg : type a. Desc a ->
-- Code { n : a } String` compiles, because a GADT branch's equation refines
-- `a` legitimately.  What no spelling allows is CONSUMING the value generically,
-- and a generic payload renderer is the thing the walk would need.

import Staging


type Desc a
    = DInt : Desc Int
    | DStr : Desc String


link : type a. Desc a -> a -> String
link d v =
    case d of
        DInt ->
            "/" ++ String.fromInt v

        DStr ->
            "/" ++ v


main : String
main =
    link DInt 42
