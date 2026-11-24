module LabelName exposing (main)

-- A7b's PROOF ROW, stage 2: this program knows nothing about labels.  The
-- name it prints arrived as BYTES from `LabelGen.emit`, which read it off a
-- witness's carried label through `labelName` at compile time — so the staged
-- program's variable name IS the witness's label (the label-typed staged
-- variable, ledger #222's claim made true for the name itself).
import LabelNameStage exposing (labelNameOf)


main : String
main =
    labelNameOf
