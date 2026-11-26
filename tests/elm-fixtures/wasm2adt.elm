module Wasm2Adt exposing (main)

-- W2 boundary, box kind VECTOR/ADT: a constructor value is the runtime's
-- {tag, args..} vector, so boxing it boxes its TAG SYMBOL (tag 2) as element 0
-- and its argument as element 1.  The round trip back out must be the same
-- value.

main =
    vectorGet (vectorSet (vectorMake 1) 0 (Just 7)) 0 == Just 7
