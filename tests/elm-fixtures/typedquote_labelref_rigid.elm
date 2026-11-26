module TypedQuoteLabelrefRigid exposing (main)

-- NEGATIVE (L1d U2, N2): A REFERENCE UNDER A RIGID CONTEXT HAS NO MEMBERSHIP.
--
-- The first splice fixes the quote's context to the signature's RIGID `env`
-- (`compile w : Code env Int` unifies the fresh context variable with it), so
-- the second hole — the label reference `.~(Label "x").` — is checked against
-- `env` and the store holds no equation saying `env` has a field `x`.
--
-- The row pins the NAMED diagnostic (`a label reference needs its label in the
-- code's context`): the plain unifier message would name a rigid variable and a
-- row, not the rule. A compiler that licensed a reference by its SPELLING (a
-- syntactic "some binder is around" check) would accept it and red the row —
-- which is the brief's design (A) and the reason it was rejected (F3/F4).
--
-- The same shape WITHOUT the first splice refuses at the quote's RESULT instead
-- (`type variable … is rigid … cannot be unified with {x:a| b}`): a reference
-- BINDS a flex context, and a rigid `env` cannot be bound to it. Both are
-- refusals; this row pins the reference rule's own words.

type Has l t env
    = Here : Label l -> Has l t { l : t | rho }


compile : type env. Has l Int env -> Code env Int
compile w =
    .[ 1 ].


f : type env. Has l Int env -> Code env Int
f w =
    .[ .~(compile w). + .~(Label "x"). ].


main : Int
main =
    0
