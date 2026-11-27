module GivenAltTwoInstances exposing (main)

-- REPRODUCER, NOT A PROGRAM (A3 U4). This is `GivenAlt.elm` with a SECOND `Alt`
-- instance added — trout's First *and* Last — and it is EXPECTED TO BE REFUSED:
-- the parametric consumer's flexible `a` unifies with BOTH instances, so
-- uniqueness-per-resolution fails and resolution refuses by name. It carries NO
-- gate row (the ambiguity refusal already has one, `a3_given_ambig`, which names
-- two MODULES); it exists so the README's claim is reproducible from the tree.
-- The oracle is the `err …` payload, not the exit code.

-- THE TROUT `Alternative` SHAPE, RESOLVED (A3 U4; plan §7 U4).
--
-- trout's `Alternative` is the abstraction the trout lane queued A3 for (TODOS
-- group I, I2): a class with an `empty` and a choice operation, instantiated
-- per payload type (First/Last, a parser's alternative, …). This is that shape
-- in the smallest program that RUNS, with the one class-shaped part of trout
-- that needs resolution and without the part that needs HKT (A5, parked):
-- `Alt a` is a class over a payload TYPE, not over a type constructor.
--
-- THREE SEATS, the A3 surface:
--
--   * `type Alt a = Alt { empty : a, orElse : a -> a -> a }` — the class. Its
--     dictionary is a record of functions, exactly the shape a hand-written
--     instance already was before A3: no new runtime construct.
--   * `given altFirst : Alt (First Int)` — the INSTANCE DECLARATION. The marker
--     makes the declaration a row of the instance table; the signature is the
--     class constraint; the value is the ordinary dictionary it names.
--   * `choice : (given Alt a) -> List a -> a` — the USE SITE. The first
--     parameter is the IMPLICIT parameter; the constraint is resolved ONCE at
--     the clause, before the body, against the scoped table (self, then
--     bare-exposed imports, then the implicit Prelude) and the choice is
--     recorded (`CheckedUnit.givenChoices`).
--
-- `choice` is PARAMETRIC in `a` and its body never names the dictionary type:
-- it takes the class's own record payload and folds with it. That is the
-- paper's claim on this example — one consumer, written once, with the
-- instance chosen by the resolver, not by the caller.
--
-- THE DICTIONARY IS AN ORDINARY ARGUMENT (plan §6, ratified D2): `foldAlt` takes
-- the record explicitly (it is NOT a `given` function), and `choice`'s body
-- hands it along. Nothing here needs a new runtime construct.
--
-- WHAT IS DELIBERATELY ABSENT — and it is a MEASURED boundary, not an
-- oversight: a SECOND instance of `Alt` (trout's First *and* Last) makes the
-- PARAMETRIC consumer refuse. `a` is flex at the clause head, so both
-- instances unify with `Alt a` and uniqueness-per-resolution fails:
--
--     err type error at <clause>:10: ambiguous instance for <Mod>.Alt a: <Mod>, <Mod>
--
-- That is the admitted incompleteness of v1's resolution (White/Bour/Yallop
-- §2.2: ambiguity errors are incomplete; plan §10-iii, over-refusal is the
-- documented price). The workaround today is a CONCRETE constraint
-- (`(given Alt (First Int))`, the codec example's shape) or one instance per
-- class in scope. `given-codec/` shows the concrete spelling and
-- `docs/implicits.md` records the rule.
--
-- WOULD FAIL: a resolution that never ran (no instance for GivenAlt.Alt a), a
-- wrong choice (another dictionary's answer), a per-BRANCH resolution
-- (`choice`'s body cases over the dictionary, so a second recorded choice
-- would appear), and an insertion that bypassed the checker (the dictionary
-- would not meet the erased `Alt a` domain).


type Alt a
    = Alt { empty : a, orElse : a -> a -> a }


type First a
    = First (Maybe a)


type Last a
    = Last (Maybe a)


pickFirst : First a -> First a -> First a
pickFirst (First x) (First y) =
    case x of
        Just _ ->
            First x

        Nothing ->
            First y


pickLast : Last a -> Last a -> Last a
pickLast (Last x) (Last y) =
    case y of
        Just _ ->
            Last y

        Nothing ->
            Last x


given altLast : Alt (Last Int)
altLast =
    Alt { empty = Last Nothing, orElse = pickLast }


given altFirst : Alt (First Int)
altFirst =
    Alt { empty = First Nothing, orElse = pickFirst }


foldAlt : { empty : a, orElse : a -> a -> a } -> List a -> a
foldAlt r xs =
    case xs of
        [] ->
            r.empty

        x :: rest ->
            r.orElse x (foldAlt r rest)


choice : (given Alt a) -> List a -> a
choice d xs =
    case d of
        Alt r ->
            foldAlt r xs


renderFirst : First Int -> String
renderFirst (First m) =
    case m of
        Just n ->
            String.fromInt n

        Nothing ->
            "none"


main : String
main =
    renderFirst (choice [ First (Just 7), First Nothing, First (Just 9) ])
        ++ "|"
        ++ renderFirst (choice [ First Nothing ])
