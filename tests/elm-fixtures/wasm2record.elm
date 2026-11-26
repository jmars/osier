module Wasm2Record exposing (main)

-- W2 boundary, box kind RECORD: a record is an assoc list — a cons spine of
-- (field-name symbol, value) pairs — so boxing it boxes cons cells, tag-2
-- symbol cells AND a non-ASCII string value.  The round trip back out is the
-- same record.

main =
    vectorGet (vectorSet (vectorMake 1) 0 { x = 1, y = "héllo" }) 0 == { x = 1, y = "héllo" }
