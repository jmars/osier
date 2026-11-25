module TypedQuoteBadbody exposing (main)

-- NEGATIVE (H2 oracle E): a typed quote whose body is ILL-TYPED under BOTH
-- stores is an ORDINARY type error — NOT the tier_R escape. The gate row pins
-- the ordinary unifier message, so a compiler that classified every failed
-- body as tier_R would fail this row.

main : Code Int
main =
    .[ 1 + "x" ].
