module G13PosSelect exposing (main)

-- POSITIVE (the crux selection, compile-clean guard): the domain-preserving
-- READ under a branch-local row refinement. No concrete call site is written:
-- a concrete record row cannot commit a label VARIABLE (MEASURED, the
-- "missing field l"/"missing field x" refusals in this battery), so this row
-- guards the rule's acceptance direction only.

type Has l t rho
    = Here : Has l t { l : t | rho }
    | There : Has l t rho -> Has l t { k : s | rho }


select : type rho l t. { rho | l : t } -> Has l t rho -> t
select r h =
    case h of
        Here ->
            r.l

        There rest ->
            select r rest


main : Int
main =
    0
