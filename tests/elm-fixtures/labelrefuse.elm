module LabelRefuse exposing (main)

-- A7c (F1b): the refusal the surface rule DOES cause NAMES its binder. The
-- signature binds `l` (`type l .`) and names it (`Label l`), so the record's
-- field `l` is the label VARIABLE — and a body that selects it by name cannot
-- be typed. Before A7c the message was the unifier's own
-- `type variable a is rigid (from the signature) and cannot be unified with
-- {l:a| b}`, which names nothing the programmer wrote.
--
-- Must ERROR, naming the label variable.

f : type l. Label l -> { l : Int } -> Int
f lbl r =
    r.l


main : String
main =
    String.fromInt (f (Label "x") { l = 3 })
