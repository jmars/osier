module W32biglit exposing (main)

-- THE INT LITERAL'S i32 BAND, END TO END (js/wasm w32 P2b).  At
-- QBE_WORDWIDTH=32 an Int literal in [2^28, 2^31) is not a fixnum — the low
-- three bits are the tag, so the fixnum band stops at 2^28 — and it must cross
-- as the code-13 BOXED word (one 4-byte word of payload).  `Js.Emit` used to
-- emit `$wasmEx.__box_int(n)`, whose w32 body is the IDENTITY of its argument:
-- the raw integer then circulated as a value word and decoded as the fixnum
-- n/8 (or as a heap pointer, a kind-0 trap).
--
-- The literal is chosen inside the band and off the fixnum grid so a raw
-- integer cannot pass by accident.  Expected stdout: 300000000.
main =
    300000000
