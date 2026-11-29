module AliasSwapHang exposing (main)

-- RED-FIRST (A4 U0, Finding B — a compiler HANG on the pristine compiler): every
-- alias numbered its sentinel variables from -1 in its OWN conversion, so an
-- alias of an alias handed `P`'s sentinels arguments that WERE the same
-- sentinels. `expandAliasBody`'s substitution then mapped a sentinel to itself
-- and `Rep.zonk` followed it forever: MEASURED on the pristine tree this exact
-- file HANGS (killed at 60 s, `node run.js` rc 124). Each alias now owns a
-- disjoint sentinel range, so `q.snd` really is the swapped `Int` and the
-- program runs natively.
type alias P x y =
    { fst : x, snd : y }


type alias Q a b =
    P b a


q : Q Int String
q =
    { fst = "s", snd = 1 }


main : String
main =
    String.fromInt q.snd ++ q.fst
