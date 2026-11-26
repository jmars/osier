module Wasm2Cons exposing (main)

-- W2 boundary, box kind CONS SPINE: `1 :: 2 :: []` boxes recursively (two cons
-- cells and the nil terminator) into a vector element, and the value that
-- comes back out is unboxed cell by cell — so the comparison pins the car, the
-- cdr AND the terminal nil, not just the tag.

main =
    vectorGet (vectorSet (vectorMake 1) 0 (1 :: 2 :: [])) 0 == (1 :: 2 :: [])
