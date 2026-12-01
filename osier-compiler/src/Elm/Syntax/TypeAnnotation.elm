{- From stil4m/elm-syntax 7.3.9 (MIT, Copyright (c) 2018 Mats Stijlaart).
Diverged locally: the JSON codecs are pruned by
osier-compiler/selfhost/prune_codecs.py (the parse -> typecheck -> lower
path never serializes the AST).
-}

module Elm.Syntax.TypeAnnotation exposing
    ( TypeAnnotation(..), RecordDefinition, RecordField
    )

{-| This syntax represents the type annotation syntax.
For example:

    Int -> String


## Types

@docs TypeAnnotation, RecordDefinition, RecordField


-}

import Elm.Syntax.ModuleName as ModuleName exposing (ModuleName)
import Elm.Syntax.Node as Node exposing (Node)


{-| Custom type for different type annotations. For example:

  - `GenericType`: `a`
  - `Typed`: `Maybe (Int -> String)`
  - `Unit`: `()`
  - `Tuples`: `(a, b, c)`
  - `Record`: `{ name : String}`
  - `GenericRecord`: `{ a | name : String}`
  - `FunctionTypeAnnotation`: `Int -> String`
  - `Bound`: `(type a. a -> a)` — the nested `type` binder (rank-2, A2)
  - `HoleType`: `_` — an annotation hole (M1 U1)
  - `Given`: `(given Decode a)` — an implicit parameter (A3 U1)

THE NESTED `type` BINDER (A2, rank-2): `Bound names inner` is the SAME
`type <names>+ .` prefix a signature HEAD already carries (`type a. a -> a`,
`Signature.bound`), written INSIDE a parenthesized type —
`( type a. a -> a ) -> Int`.  The parser admits the prefix anywhere a
parenthesized type may sit (argument, tuple element, record field, ctor
argument), i.e. it accepts a SUPERSET of the rank-2 surface; what a POSITION
means — and whether this becomes a `TForall` in `Type.Representation` — is the
converter's and the checker's business (rank-2 U2), and a `Bound` in a position
that is not a function's argument is refused there by name.

`HoleType` is the TYPE hole (M1, the magic-codegen arc's surface unit): the
BARE `_` in a type annotation.  It carries nothing — the checker allocates a
fresh variable for it and the body's demands constrain that variable; until the
close (M1 U2) lands, the checker refuses every `HoleType` BY NAME at the unit's
door.  Exactly the bare underscore is admitted (`_x` in an annotation stays a
parse error, the `HoleExpr` precedent in `Elm/Parser/Expression.elm`).

THE IMPLICIT PARAMETER (A3, modular implicits): `Given constraint` is the
`given` prefix written inside a parenthesized type — `(given Decode a)`, i.e.
the class head applied to the type the instance is wanted at.  It carries the
CONSTRAINT annotation exactly as written (a `Typed` whose head is the class
name), and it is an OPTIONAL prefix of the parens arm — the same seat as the
nested `type` binder, so `(given C a)` is one marker and `( (given C a), Int )`
is a tuple whose first element is one.  The prefix is admitted in a SUPERSET of
the positions it will mean something in (the rank-2 rule's shape): which
position may carry it is the checker's business.  What the constraint MEANS —
the instance the resolver returns, and the dictionary argument it elaborates to
— is the checker's business too (A3 U2): a constraint on a signature's arrow
domain is resolved against the instance table, a constraint over a `type`
binder's variable is DEFERRED to the instantiation site (P6/U4), and every
other seat is refused BY NAME at the unit's door.

-}
type TypeAnnotation
    = GenericType String
    | Typed (Node ( ModuleName, String )) (List (Node TypeAnnotation))
    | Unit
    | Tupled (List (Node TypeAnnotation))
    | Record RecordDefinition
    | GenericRecord (Node String) (Node RecordDefinition)
    | FunctionTypeAnnotation (Node TypeAnnotation) (Node TypeAnnotation)
    | Bound (List (Node String)) (Node TypeAnnotation)
    | HoleType
    | Given (Node TypeAnnotation)


{-| A list of fields in-order of a record type annotation.
-}
type alias RecordDefinition =
    List (Node RecordField)


{-| Single field of a record. A name and its type.
-}
type alias RecordField =
    ( Node String, Node TypeAnnotation )


