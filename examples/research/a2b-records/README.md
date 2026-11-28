# Modules as records: a record whose fields are polytyped functions

A2b (the rank-2 position widening) made a nested `type` binder legal and
**checked** at three positions: a record field, an arrow's result, and an
annotated `let`. This example is the shape the **field** position exists for —
the modules-as-records keystone: a record whose fields are independently
polymorphic operations, used as a module.

`Records.elm` is:

- the **module signature** `Module`, a record alias with two fields, each
  carrying its own binder:

  ```elm
  type alias Module =
      { twice : (type a. (a -> a) -> a -> a)
      , pair : (type b. b -> ( b, b ))
      }
  ```

- the **module implementation** `impl`, a record literal **checked against the
  signature**: each field's lambda meets that field's skolemised binder
  (skolemise → check → escape → unmark), so `twice` really is `a`-generic and
  `pair` really is `b`-generic. The signature is a contract, not a comment —
  `RefuseRigid.elm` is the same record with a `twice` that only works at
  `number`, and it is refused by the unifier (`cannot unify number with a`);

- a **consumer** `use : Module -> String` that reads each field at **two
  instantiations** — `twice` at `Int` and at `String`, `pair` at `Int` and at
  `String`. Each read instantiates the field's binder freshly; sharing one
  instantiation would red the second read with the rank-1 wall
  (`cannot unify Int with String`).

## The measured line

Built through the ordinary native path (`tools/qbe/qbe-mk.sh` over
`Records.elm`), `A2bRecords.main` prints, verbatim:

```
"3|x!!|3|y"
```

The four quarters are the two fields at their two instantiations: `twice`
applied twice to `(+1)` from `1` gives `3`, and twice to `(++ "!")` from `"x"`
gives `x!!`; `pair` at `3` gives `(3, 3)` whose first is `3`, and at `"y"` gives
`("y", "y")` whose second is `y`. The gate row `a2b_modrec` pins that line
(`tests/elm-fixtures/expected/a2b_modrec.txt`).

## The boundary this example states

The module is an ordinary **value** of an ordinary record type. What A2b
legalizes is a binder **inside** the record's field types, checked where the
signature puts it; what stays parked is the *functor elaboration* — a
first-class module value whose own type is a polytype — so `RefuseAlias.elm`
keeps the bare-synonym spelling refused by name (a module signature must spell
its fields). The two refusals beside the positive row are the two ways a
reader will first try to write this example wrong:

- `RefuseRigid.elm` — a field that is not as polymorphic as the signature
  promises: `cannot unify number with a`;
- `RefuseAlias.elm` — a module signature written as a bare polytype instead of
  a record: the position rule's own message (`a \`type\` binder is allowed only
  in a function's argument or result position, a record field, or a let
  annotation`).

The example uses no staging, so it is not listed in `docs/staging.md`.
