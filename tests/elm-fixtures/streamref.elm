module Streamref exposing (main)

{-| THE STREAMREF SEAT, end to end: `stdout`/`stdin` are the runtime's
values-table names, lowered (in BOTH backends) as a symbol then the `value`
prim, and a stream is consumed by the fd prims — no effect loop, no
`Platform.worker`, and therefore no `exec-plan` in the way.

THE THREE PROBES, each chosen so a wrong seat changes the bytes:

  * A FILE STREAM READ IN 4-BYTE CHUNKS.  `open "in"` on hello.txt
    ("hello\n", 6 bytes) answers a FILE stream; `sumChunks` reads up to
    `chunkSize` bytes per chunk and sums them until the first `readByte` past
    the last byte answers -1.  Six bytes is ONE full chunk plus a TWO-byte
    tail, so the pin covers the short final chunk as well as the full one:
    104+101+108+108+111+10 = 542.
  * THE OUTPUT SIDE IS A STREAMREF: 'S' (83) goes to `stdout` through
    `write-byte`, and the model (the sum) is printed after it, so this row's
    expected bytes are `S542`.  The byte's POSITION is the proof that the
    stream word resolved through the values table to fd 1 — a stream that did
    not resolve would land the byte (or die) elsewhere.
  * THE MODEL IS THE SUM, not a flag: an off-by-one chunk, a byte read twice, or
    a chunk loop that stops one byte early all move 542.

MEASURED, both lanes, this tree: native w64 `S542`, rc 0; js/w32
`OSIER_BACKEND=js QBE_WORDWIDTH=32` `S542`, rc 0.  RED FIRST on the js lane:
before the StreamRef arm landed, the same compile answered
`js: StreamRef (*stinput*) names the runtime's code-11 stream cell [fd, flags],
which this half does not lower: …` — the seat was a NAMED REFUSAL, not a wrong
answer.

WHY A PLAIN `main : Int` (and not a worker): `stdin`/`stdout` need no boot to
be CONSUMED.  `Mid.FromAst` turns the names into `StreamRef`s and the fd prims
(`read-byte`/`write-byte`/`open`/`close`) are ordinary served prims, so the
shortest honest proof of the seat is a program with no Task kernel at all.  The
effect-loop fixtures that also carry a `StreamRef` (the twelve `Platform.worker`
rows) are blocked on `exec-plan`, which is the effect loop's seat, not this
one's — `docs/js-backend.md` names it.
-}


chunkSize : Int
chunkSize =
    4


-- Up to `n` more bytes from `stream`, summed onto `acc`; stops at EOF.
sumTimes stream n acc =
    if n <= 0 then
        acc

    else
        let
            b =
                readByte stream
        in
        if b < 0 then
            acc

        else
            sumTimes stream (n - 1) (acc + b)


-- Chunks until the stream is empty: the first byte of each chunk is read here
-- so EOF is a -1 BEFORE a chunk is counted, never "a chunk that added 0".
sumChunks stream acc =
    let
        b =
            readByte stream
    in
    if b < 0 then
        acc

    else
        sumChunks stream (sumTimes stream (chunkSize - 1) (acc + b))


main : Int
main =
    let
        s =
            open "tests/elm-fixtures/input/hello.txt" "in"

        total =
            sumChunks s 0

        _ =
            close s

        _ =
            writeByte 83 stdout
    in
    total
