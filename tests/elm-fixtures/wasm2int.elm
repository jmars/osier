module Wasm2Int exposing (main)

-- W2 boundary, box kind INT: the 42 crosses INTO wasm (__box_int, tag 0 and
-- its payload word) as a vector element and comes back OUT through the tag-0
-- unbox arm, so the payload is pinned, not just the tag.

main =
    vectorGet (vectorSet (vectorMake 1) 0 42) 0
