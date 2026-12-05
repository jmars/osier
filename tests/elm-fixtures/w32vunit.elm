module W32vunit exposing (main)

-- THE `unit` SEAT, END TO END (js/wasm w32 P2a).  The value-model emitter's
-- RawWordLoad/RawWordStore arms used to ignore the IR's `unit`, so at
-- QBE_WORDWIDTH=32 a `vload` in a user `.mid` read 8 bytes at an 8-byte stride
-- where the native w32 lane reads 4 at 4.  The `.mid` (W32VUnitMid.mid) is the
-- reader; this module builds the block it reads — a 2-tuple, whose body is two
-- value words — and the answer is the same at both widths when the stride is
-- right.
--
-- Expected stdout: 160 — the tuple's raw tail WORD (20 << 3), the same number
-- at both widths.  MEASURED pre-fix: js-w32 answered 0.
main =
    W32VUnitMid.el ( 10, 20 )
