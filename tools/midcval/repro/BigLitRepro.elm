module BigLitRepro exposing (main)

-- ITEM D — THE REAL-DEFUN REPRODUCER, SEED-LESS (handoff-midc-validator-repro-plan).
--
-- WHY THIS FIXTURE EXISTS.  The validator's first real row (ledger #315) is a
-- byte cursor inside `Mid.RtLayout.bigLiteralFitsFixnum` (osier-compiler/src/
-- Mid.RtLayout.elm:1458, EXPOSED at :23): on the SEED's emit `%t132` was read
-- as a heap byte pointer, the lexicographic compare stores `%t141 = add %t132,
-- 1` back into a slot the `live` bump covers, and the word-arm scan
-- (runtime.mid:6994-7003) reads `v & 7` — tag 1 FOLLOWS it as a heap object,
-- tag 7 POISONs.  ON THE CURRENT EMIT `%t132` IS A BYTE INDEX, NOT A POINTER:
-- `%t132 =l loadl %s6` is the loop's counter (`%t141 =l add %t132, 1` is the
-- increment, `%t136 =l add %t157, %t132` a base+index address), so this emit
-- computes no cursor word — the seed's shape and this emit's are not the same
-- program, which is why the script reads the slots out of the emit instead of
-- assuming them.  The MECHANISM is reproduced and proven by
-- tools/midcval/repro/run-cursor-repro.sh (ledger #360); this fixture asks the
-- question that one does not: does the REAL defun, on the REAL compiler's
-- emit, ever put a word like that in a scanned slot across a collection?
--
-- NO SEED IS INVOLVED.  The compiler's own sources are compiled here as a
-- PROGRAM: this module imports `Mid.RtLayout` (a source module, passed on the
-- compiler's command line) and calls the defun, so the emit contains the real
-- `q_Mid_x2eRtLayout_x2ebigLiteralFitsFixnum` — the same IL the bootstrap seed
-- contains, with no 58-minute `--freeze`.
--
-- THE LOOP IS THE POINT.  `drive` allocates one cons per iteration (and
-- consumes it, so nothing prunes it) and then calls the defun TWICE:
--
--   * `zerosDigits` is 500 leading zeros and a digit: `leadingZeros` recurses
--     500 deep, and each `String.dropLeft` allocates — so the defun itself,
--     not the driver, owns most of the allocation, and the scavenges land
--     inside the defun where the cursor lives;
--   * `boundDigits` is 19 digits (the same LENGTH as `wordFixnumLimit`), which
--     takes the lexicographic-compare arm — the arm whose body is the byte
--     loop.
--
-- The program prints the number of TRUE verdicts, so a wrong answer is visible
-- without a golden file: 2000 iterations, `zerosDigits` fits and `boundDigits`
-- (2^60 + 1) does not, so the correct output is exactly 2000.
--
-- Run it through tools/midcval/repro/run-biglit-repro.sh; do not read this file
-- as a claim about the outcome — the README carries the measured one.

import Mid.RtLayout exposing (bigLiteralFitsFixnum)


main =
    drive 2000 0


drive n acc =
    case n :: [] of
        m :: _ ->
            if m == 0 then
                acc

            else
                let
                    verdict =
                        fits zerosDigits + fits boundDigits
                in
                drive (m - 1) (acc + verdict)

        [] ->
            acc


fits digits =
    if bigLiteralFitsFixnum digits then
        1

    else
        0


-- 500 leading zeros then a digit: `leadingZeros` walks all of them, and each
-- step allocates the dropped string.
zerosDigits =
    "000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000009"


-- 19 digits — the same length as `wordFixnumLimit` (1152921504606846976), so
-- the length test falls through to the lexicographic byte loop.  2^60 + 1 does
-- not fit.
boundDigits =
    "1152921504606846977"
