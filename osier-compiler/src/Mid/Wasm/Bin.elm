module Mid.Wasm.Bin exposing
    ( Bytes
    , activeElemSegment
    , base64
    , funcTable
    , funcref
    , memoryLimits
    , moduleBytes
    , s64
    , section
    , u32
    , utf8
    , utf8Bytes
    , vec
    )

-- Mid.Wasm.Bin — the WebAssembly BINARY format's byte writers (W1 of the
-- wasm plan, handoff-jsbackend-wasm-plan §2 D1).
--
-- WHY THE COMPILER WRITES THE BYTES ITSELF: no assembler exists in this image
-- (MEASURED at plan time: no wat2wasm/wasm2wat/binaryen) and the plan's D1
-- decision is that the compiler emits the binary, so the format's encoding
-- lives here instead of in a tool the build cannot reach.  The alternative
-- (`emit .wat text and assemble`) was rejected for the same reason, and a
-- base64 STRING inside the generated JS is how the bytes reach the host
-- (Main.elm's emit port is a list of strings — see §2 D1).
--
-- A `Bytes` is a `List Int` of byte values 0..255.  That is the whole
-- representation: a section is written once, in order, by the emitter that
-- knows the module's shape, so no mutable buffer and no builder monad.  It is
-- O(n) per `++` at each site, which is why the assembler below always APPENDS
-- a whole section at a time (one `++` per section, not one per byte); a
-- chunked builder is the W4 scale step if the whole-runtime module makes emit
-- time visible.
--
-- LEB128 is written with `//` and `modBy` only, never `Bitwise`: the Osier
-- subset this tree's new modules stay inside has no bitwise primitives
-- (handoff-jsbackend-wasm-plan's invariants list; `List.sortBy` was the
-- precedent that caught a subset violation at --emit-check).
--
-- THE RESIDUE IS NOT `modBy 128 n` ON ITS OWN, AND THAT IS LOAD-BEARING: this
-- module is compiled by TWO compilers with DIFFERENT `modBy`.  elm/core's
-- `modBy` is FLOORED (`modBy 128 (-8)` = 120); the selfhost Prelude's is the
-- truncating remainder `x - (x // n) * n` (`modBy 128 (-8)` = -8 — Prelude.elm
-- :856-858, pinned by the `s4w` gate rows).  So `x - modBy 128 x` is an exact
-- multiple of 128 on the node lane and NOT on the native one: the old
-- `s64Go` emitted -8 itself as a "byte", which is outside the 0..255 domain the
-- base64 writer assumes, and the .js artifact the native compiler emitted
-- carried the wrong constant (MEASURED, P-a: node `i64.const -8` vs elmc
-- `i64.const 0` at code-section byte 5484 — the wasm module then failed
-- `WebAssembly.validate`).  `lowBits` below shifts a negative residue up into
-- [0, 128) with `//`/`modBy`/comparison only, so BOTH lanes encode every value
-- identically; it is the lane-independent spelling of the one line this file's
-- two-lane semantics had silently split.
--
-- WHAT IS DELIBERATELY NOT HERE (recorded, not faked): the f32/f64 bit
-- encoders (W1's word-class slice has no float constants — a float literal is
-- a LOUD refusal in Mid.Wasm.Emit, not a silently-misencoded double), the
-- `import` section (W1's module imports nothing — the host seats in §2 D3(iii)
-- are W2+), and the `start` section (the boot is an EXPORT the host calls, not
-- the module's own entry).  The `data` section and the TABLE/ELEMENT pair have
-- writers now — W4 and W8b filled them in — because both are content the
-- emitter derives from the tree (static bytes; the reached defuns).


{-| A byte string: values 0..255, in file order.
-}
type alias Bytes =
    List Int


-- ============================ THE MODULE ============================


{-| The 8-byte preamble plus the sections, in the order the caller lists them.
The section ORDER is the caller's (the format requires increasing section ids,
and `Mid.Wasm.Emit` emits them in that order); this function only writes the
magic and the version.
-}
moduleBytes : List Bytes -> Bytes
moduleBytes sections =
    [ 0x00, 0x61, 0x73, 0x6D, 0x01, 0x00, 0x00, 0x00 ] ++ List.concat sections


{-| One section: id byte, then its byte length as u32, then the content.
-}
section : Int -> Bytes -> Bytes
section ident body =
    ident :: (u32 (List.length body) ++ body)


-- ============================ THE FUNCTION TABLE ============================
-- W8b (plan §2(a), the WASM-side closure route): a wasm CODE POINTER is an
-- index into a TABLE, and the only instruction that calls through one is
-- `call_indirect`.  Both halves live here for the same reason the sections do:
-- the format's encoding, not a tool the build cannot reach.


{-| The element type of a function table — `funcref`, the only reference type
this module's tables carry.  Its own binding so the table and the element
segment cannot spell it differently.
-}
funcref : Bytes
funcref =
    [ 0x70 ]


{-| The table section's ONE table: `funcref` with a fixed size.  The limits
flags byte is 0x00 — a minimum and NO maximum — so the table cannot grow: every
slot this module can ever call is one the element segment filled, which is the
index a `RawSym` bakes in.
-}
funcTable : Int -> Bytes
funcTable n =
    funcref ++ [ 0x00 ] ++ u32 n


{-| One ACTIVE element segment over table 0: flags 0x00 (active, table 0, a
function-index vector), the offset as an `i32.const` expression, then the
function indices.  Element `k` of the vector lands in table slot
`tableOffset + k`, so the vector's ORDER is the index mapping and the order must
be deterministic (`Mid.Wasm.Emit` builds it in reach order).
-}
activeElemSegment : Int -> List Int -> Bytes
activeElemSegment tableOffset funcIndices =
    -- `i32.const`'s operand is signed LEB128; `s64` below IS that encoder (the
    -- encoding is width-independent for a non-negative offset).
    [ 0x00, 0x41 ] ++ s64 tableOffset ++ [ 0x0B ] ++ u32 (List.length funcIndices) ++ List.concatMap u32 funcIndices


-- ============================ THE MEMORY ============================
-- W8d (plan §2b, the pinned ceiling): the module's ONE memory carries a
-- MAXIMUM as well as a minimum, so `memory.grow` past the pin FAILS (it answers
-- -1) instead of growing until the engine's own 4 GiB bound.  That is what
-- makes exhaustion a moment the emitted code can name (`Mid.Wasm.Emit`'s
-- `__alloc` calls the `osier_out_of_memory` import on a failed grow).


{-| The memory section's one memory: limits flags `0x01` (a minimum AND a
maximum), then both page counts.  `0x00` — a minimum and no maximum — was the
pre-W8d shape and is still what `funcTable` uses for the TABLE (a table cannot
grow here at all, which is a different statement).
-}
memoryLimits : Int -> Int -> Bytes
memoryLimits minPages maxPages =
    [ 0x01 ] ++ u32 minPages ++ u32 maxPages


-- ============================ LEB128 ============================


{-| Unsigned LEB128 — section/vector lengths, indices, memory offsets.  `0`
encodes as one zero byte, never as the empty list.
-}
u32 : Int -> Bytes
u32 n =
    if n < 0 then
        -- A negative length/index is a compiler bug, not an input: encode it
        -- as 0 rather than emit a wrong-width stream that a wasm engine would
        -- read as a different number.
        [ 0x00 ]

    else
        u32Go n []


u32Go : Int -> Bytes -> Bytes
u32Go n acc =
    let
        low =
            modBy 128 n

        rest =
            n // 128
    in
    if rest == 0 then
        List.reverse (low :: acc)

    else
        u32Go rest ((low + 128) :: acc)


{-| Signed LEB128 — `i64.const`'s operand.  The termination rule is the
format's: stop when the remaining bits are all sign bits AND the byte's own
sign bit (0x40) agrees with them.
-}
s64 : Int -> Bytes
s64 n =
    s64Go n []


{-| The 7-bit residue, in [0, 128).  `modBy` alone cannot supply it: it is
FLOORED under elm/core and TRUNCATING under the selfhost Prelude (see this
file's header), so a negative `n` yields a negative residue on one lane.  The
shift-up is what makes the two agree, and `(n - low)` stays an exact multiple of
128 for either sign, so the `//` below is exact and not a rounding decision.
-}
lowBits : Int -> Int
lowBits n =
    let
        m =
            modBy 128 n
    in
    if m < 0 then
        m + 128

    else
        m


s64Go : Int -> Bytes -> Bytes
s64Go n acc =
    let
        low =
            lowBits n

        rest =
            (n - low) // 128
    in
    if (rest == 0 && low < 64) || (rest == -1 && low >= 64) then
        List.reverse (low :: acc)

    else
        s64Go rest ((low + 128) :: acc)


-- ============================ STRUCTURES ============================


{-| A vector: its length as u32, then the elements' bytes in order.
-}
vec : List Bytes -> Bytes
vec items =
    u32 (List.length items) ++ List.concat items


{-| A name: its UTF-8 BYTE length as u32, then the bytes.  Export names and
local/global names use this shape.  UTF-8 is spelled out rather than assumed
ASCII because an export name is a `Mid.Ir` defun key (a source identifier,
which the language allows to be non-ASCII) — a silent truncation here would
export a different name.
-}
utf8 : String -> Bytes
utf8 s =
    let
        codes =
            List.map Char.toCode (ByteString.toList s)
    in
    u32 (List.sum (List.map utf8Width codes)) ++ List.concatMap utf8Char codes


{-| The same bytes WITHOUT the length prefix — the `data` section's content
form (W4: a `rawstr`'s bytes, NUL-terminated by the caller).  Kept beside
`utf8` so the two spellings of "this character's bytes" cannot disagree.
-}
utf8Bytes : String -> Bytes
utf8Bytes s =
    List.concatMap utf8Char (List.map Char.toCode (ByteString.toList s))


{-| The byte count a code point occupies.  Kept as its own function so the
length and the bytes cannot disagree.
-}
utf8Width : Int -> Int
utf8Width code =
    if code < 0x80 then
        1

    else if code < 0x800 then
        2

    else if code < 0x10000 then
        3

    else
        4


utf8Char : Int -> Bytes
utf8Char code =
    if code < 0x80 then
        [ code ]

    else if code < 0x800 then
        [ 0xC0 + code // 64, 0x80 + modBy 64 code ]

    else if code < 0x10000 then
        [ 0xE0 + code // 4096
        , 0x80 + modBy 64 (code // 64)
        , 0x80 + modBy 64 code
        ]

    else
        [ 0xF0 + code // 262144
        , 0x80 + modBy 64 (code // 4096)
        , 0x80 + modBy 64 (code // 64)
        , 0x80 + modBy 64 code
        ]


-- ============================ BASE64 ============================
-- The artifact's transport (§2 D1): the wasm bytes travel inside the emitted
-- JS as a base64 STRING, so the emit port (`List String`) and run.js need no
-- change.  Standard alphabet with `=` padding — `atob` decodes exactly this.


base64 : Bytes -> String
base64 bytes =
    -- W4: BLOCKED, not one recursion per 3 bytes.  The whole-runtime module this
    -- unit emits is tens of KB, and a per-triple recursion is one JS frame per
    -- triple — MEASURED here as `RangeError: Maximum call stack size exceeded`
    -- inside `base64Chunks` when the printer's closure joined the module.  A
    -- 3072-byte block keeps each recursion's depth at ~1 KiB of frames and the
    -- outer walk at n/3072 frames.
    ByteString.join "" (base64Blocks bytes)


base64Blocks : Bytes -> List String
base64Blocks bytes =
    if List.isEmpty bytes then
        []

    else
        ByteString.join "" (base64Chunks (List.take 3072 bytes))
            :: base64Blocks (List.drop 3072 bytes)


base64Chunks : Bytes -> List String
base64Chunks bytes =
    case bytes of
        [] ->
            []

        b0 :: rest0 ->
            case rest0 of
                [] ->
                    [ b64Char (b0 // 4)
                    , b64Char (modBy 4 b0 * 16)
                    , "="
                    , "="
                    ]

                b1 :: rest1 ->
                    case rest1 of
                        [] ->
                            [ b64Char (b0 // 4)
                            , b64Char (modBy 4 b0 * 16 + b1 // 16)
                            , b64Char (modBy 16 b1 * 4)
                            , "="
                            ]

                        b2 :: rest2 ->
                            b64Char (b0 // 4)
                                :: b64Char (modBy 4 b0 * 16 + b1 // 16)
                                :: b64Char (modBy 16 b1 * 4 + b2 // 64)
                                :: b64Char (modBy 64 b2)
                                :: base64Chunks rest2


b64Char : Int -> String
b64Char i =
    ByteString.slice (modBy 64 i) (modBy 64 i + 1) "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
