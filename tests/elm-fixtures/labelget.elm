module LabelGet exposing (main)

-- A7b: SELECTION BY TERM at run time.  `getField lbl r` is typed through the
-- label (`Label l`'s index is the row's head label) and lowers to the existing
-- assoc-by-label read — NO new runtime: `Prelude.getField` interns the label
-- once per step and matches the record's symbol keys, which is the same walk a
-- static `r.n` emits.  Two different labels over ONE record, so the read is
-- genuinely dynamic (a static field name could not answer both).

type Has l t rho
    = Here : Label l -> Has l t { l : t | rho }


main : String
main =
    let
        r =
            { n = 7, s = "hi" }

        n =
            case Here (Label "n") of
                Here lbl ->
                    String.fromInt (getField lbl r)

        s =
            case Here (Label "s") of
                Here lbl ->
                    getField lbl r
    in
    n ++ ":" ++ s
