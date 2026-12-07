module W32bigalloc exposing (main)

-- THE PAGE ARM OF THE CLASS LADDER (GC U2): one allocation larger than 4096
-- value words, i.e. 16 KiB at the 4-byte word — the boundary `__allocK`'s
-- `cls = 512 + ((total - 1) >>> 12)` half, whose byte size is
-- `(cls - 511) * 4096 * wordBytes`.  NO REGISTERED FIXTURE REACHED IT before
-- this one (GC U1 found the ladder arm's byte size wrong on the real door and
-- had only a hand-built probe): every other fixture's blocks are one class
-- below the page ladder, so an off-by-one there stayed green.
--
-- The shape: 14 doublings of a 3-byte string is 49,152 bytes of BYTES, which
-- `Rt.allocRaw` reserves as ONE block — 12,288 body words, class 1537, the page
-- arm.  The pin is the byte length, so a ladder whose page arm under-reserves
-- (U1's measured bug: the block was 16 KiB short) fails here rather than in the
-- walker.
--
-- NOT REGISTERED IN THE GATE (GC U2's brief forbids TestMain edits, and a row
-- registration is its own unit): this file exists so the arm has a fixture the
-- way `tools/qbe/word-arm-gcchurn/` does, and the unit's own runs exercise it.

main =
    String.fromInt (ByteString.length (grow 14 "abc"))


grow : Int -> String -> String
grow n s =
    if n <= 0 then
        s

    else
        grow (n - 1) (s ++ s)
