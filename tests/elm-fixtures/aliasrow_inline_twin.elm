module AliasrowInlineTwin exposing (main)

-- CONTROL (the ORACLE as a row pair): aliasrow_twocalls' program with the alias
-- written out inline. This refusal is PRE-EXISTING on the pristine compiler —
-- the alias spelling is the one that must be made to AGREE with it, and the fix
-- does: both must ERR 'missing field l'. (w411 kept only dis3's output, not its
-- source; re-measured on both compilers.)
f : type rho. { rho | n : Int } -> { rho | n : Int } -> Int
f a b =
    a.n + b.n


main : String
main =
    String.fromInt (f { n = 1, l = 2 } { n = 3 })
