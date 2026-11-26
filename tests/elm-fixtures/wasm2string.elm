module Wasm2String exposing (main)

-- W2 boundary, box kind STRING with NON-ASCII BYTES: "héllo" is 6 UTF-8 bytes
-- (é is 2), so the byte copy __box_string makes is what makes this 6 rather
-- than 5.  Rt.c-strlen runs INSIDE wasm and reads the cell's byte-length word;
-- Rt.string? is the tag-1 test in the same module.

main =
    if isString "héllo" then
        String.length "héllo"

    else
        0 - 1
