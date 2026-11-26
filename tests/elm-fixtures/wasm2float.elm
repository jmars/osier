module Wasm2Float exposing (main)

-- W2 boundary, box kind FLOAT: `isNumber 1.5` is the tag-12 test INSIDE wasm
-- (Rt.number? tests tags 0 and 12), and the same 1.5 then round-trips through
-- __box_float/__unbox_float as a vector element — the 8-byte payload both ways.

main =
    if isNumber 1.5 then
        vectorGet (vectorSet (vectorMake 1) 0 1.5) 0

    else
        0.0
