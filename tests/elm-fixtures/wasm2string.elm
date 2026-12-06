module Wasm2String exposing (main)

-- The W5b BOX-A-BYTES probe: box kind STRING with NON-ASCII BYTES.  "héllo" is
-- 6 UTF-8 bytes (é is 2) and 5 code points, so the artifact pins BOTH layers of
-- the dual string API in one cell: ByteString.length reads the cell's
-- byte-length word (the byte copy __box_string makes), String.length walks code
-- points.  `isString` is the runtime's tag-1 string? test
-- (Lower/Resolve.elm:602), so the probe also pins the tag the box writes.
--
-- The pin is `"6:5"`.  It used to be a lone `String.length "héllo" == 6` — the
-- BYTE model, which the code-point String surface answers 5 for — and nothing
-- referenced the file, so the stale pin could not go red (F5 of
-- handoff-dual-string-review).  Both layers now have their own answer here.

main =
    if isString "héllo" then
        String.fromInt (ByteString.length "héllo")
            ++ ":"
            ++ String.fromInt (String.length "héllo")

    else
        "-1"
