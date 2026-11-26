module Insrec exposing (main)

-- RECORD INSERTION { r | x <- v }: the free extension PREPENDS the pair onto
-- the base's chain, so a label the base does not carry yet becomes a field.
--
-- It is NOT a second door to a duplicate (ledger #550): inserting a label the
-- base ALREADY carries is refused by name (`a record field label must be
-- defined once: ...`, pinned by dupinsert), and overwriting a field the base
-- has is the UPDATE setter's job — `{ a | x = 99 }` below. The two setters
-- lower IDENTICALLY (FromAst: an insertion RHS is unwrapped to its inner
-- expression and both prepend a pair), so the update spelling keeps this
-- fixture's runtime path and its emitted bytes: MEASURED, `{ a | x <- 99 }` and
-- `{ a | x = 99 }` emit the same .ssa (sha256 294a361983f3ac3…) on main's
-- compiler.js.

base =
    { y = 1 }


insertX r =
    { r | x <- 5 }


main =
    let
        a =
            insertX base

        b =
            a.x

        c =
            { a | x = 99 }

        d =
            c.x
    in
    b + d + a.y
