module Type.Builtins exposing
    ( lookupValue
    , operatorScheme
    , recordRemove
    , recordRemoveImpl
    , removeFieldImplScheme
    , labelNameScheme
    , getFieldScheme
    , renderScheme
    , renderImpl
    , codeOfIntScheme
    , isTrusted
    , primWrapperSchemes
    , uncoveredPrimRows
    , typeConstructorArities
    )

{-| Builtin schemes: the special-variable (flex-super) operator schemes from
the plan, the schemes for every alias-table row that targets a PRIM WRAPPER
global (`<prim>.curried`), the magic `Record.remove` surface, and the
trusted-bodies set.

Name resolution is shared with the lowerer: this module imports the alias
tables from `Lower.Module` (the SINGLE source of truth, exposed for exactly
this purpose) and derives the value table FROM them, so adding a prim alias
row without a scheme here is detected by `uncoveredPrimRows` (a TestMain
drift guard), and rows targeting Prelude/Runtime globals are left to the
merged environment's schemes.

The operator rules (the plan's special vars, no typeclasses):

  - `Integer`/`Hex` -> fresh `number`; `Floatable` -> `Float` (a float literal
    is never `Int`).
  - `+` `-` `*` (and unary negation) : `number -> number -> number`.
  - `//` : `Int -> Int -> Int`;  `/` : `Float -> Float -> Float`.
  - `<` `<=` `>` `>=` `==` `/=` : `comparable -> comparable -> Bool`.
  - `&&` `||` : `Bool -> Bool -> Bool`;  `++` : `appendable -> appendable ->
    appendable`;  `::` : `a -> List a -> List a`.

`appendable` is resolved to String/List per `++` site by the Infer pass (the
zonk exception); it never survives into a generalized scheme.

This module is pure Elm (elm/core + Type.Representation/Unify + Type.Env +
the shared Lower.Module alias tables).

-}

import Dict exposing (Dict)
import Lower.Resolve as LowerModule
import Type.Env exposing (Scheme, closedCodeContext)
import Type.Representation as Rep exposing (Flex(..), Kind(..), Type(..))


{-| Resolve a value name (a `.curried` prim-wrapper global, a prim alias
spelling such as `String.append` / `writeByte`, or `Prelude.removeFieldImpl`)
to its builtin scheme. `Nothing` means "not a builtin" — resolve through the
merged environment instead.
-}
lookupValue : String -> Maybe Scheme
lookupValue name =
    Dict.get name valueTable


{-| The scheme for a binary/prefix operator used in source (e.g. `(+)`), by
operator name.
-}
operatorScheme : String -> Maybe Scheme
operatorScheme op =
    Dict.get op operatorSchemes


{-| The magic record-removal surface: `Record.remove '<label>' record`.  The
label comes from a literal and the type depends on that literal, which HM
cannot express as a scheme, so the Infer pass recognizes this reference and
rewrites it to `recordRemoveImpl` (see `handoff-elm-typecheck-artifact-3`).
-}
recordRemove : String
recordRemove =
    "Record.remove"


{-| The trusted Prelude function `Record.remove` rewrites to.  It removes the
OUTERMOST matching field only (paper `restrict`), preserving scoped labels.
-}
recordRemoveImpl : String
recordRemoveImpl =
    "Prelude.removeFieldImpl"


{-| The trusted Prelude bodies a label term's two functions lower to:
`labelName` (the identity on the label's string) and `getField` (the
assoc-by-label read).
-}
labelNameImpl : String
labelNameImpl =
    "Prelude.labelName"


getFieldImpl : String
getFieldImpl =
    "Prelude.getField"


{-| THE TYPED ROUTE'S TWO FUNCTIONS (L1c): `render : Code a -> String` is the
ONE-WAY door out of a typed quote, `codeOfInt : Int -> Code Int` the SOUND
value→text lift. Both bodies are in `Prelude.elm` and TRUSTED, because the
`Code` index is the builtin arity-1 constructor and HM cannot write it as a
source annotation. There is deliberately NO LABEL lift: an identifier token's
spelling is a run-time String that no type mentions, so its precondition cannot
be discharged at the call site the way `getFieldScheme`'s is (docs/staging.md,
"the Var position").
-}
renderImpl : String
renderImpl =
    "Prelude.render"


codeOfIntImpl : String
codeOfIntImpl =
    "Prelude.codeOfInt"


{-| The (trusted-lie) scheme for `removeFieldImpl`: `String -> a -> b` — the
result row is not the argument row, so a precise scheme does not exist; the
body is skipped by the checker (it is in `isTrusted`).
-}
removeFieldImplScheme : Scheme
removeFieldImplScheme =
    poly [ a, b ] (func [ tString, TVar a ] (TVar b))


{-| LABEL TERMS (G&J §6.2). `Label : KLabel -> KType`: a value of type `Label l`
IS a label, and the label term `Label "x"` has type `Label "x"` — the index is
the literal itself, tied by construction (see Infer's `labelLiteralName`). These
two are the only ways to touch one:

  - `labelName : Label l -> String` — the label's name. At run time a label
    value IS its string, so this is the IDENTITY.
  - `getField : Label l -> { l : t | rho } -> t` — selection through the label
    (G&J's `(·l)`). The record's row must have a label that UNIFIES with the
    label's index: a LABEL VARIABLE at its head — exactly what `Here`'s branch
    refinement gives a witness-driven read, so `read (Here lbl) r = getField
    lbl r` types — or a plain literal (`getField (Label "n") { n = 7, s = "hi"
    }` types and runs; the field need not be at the head). At run time it is
    the existing assoc-by-label read (`Prelude.getField` walks the chain) — NO
    new runtime.

Both bodies live in `Prelude.elm` and are TRUSTED (they pattern-match a record
as a raw assoc chain, which the `TRecord`-typed checker must never see), the
same shape as `removeFieldImpl`.
-}
labelNameScheme : Scheme
labelNameScheme =
    poly [ labelVar ] (func [ TCon "Label" [ TVar labelVar ] ] tString)


getFieldScheme : Scheme
getFieldScheme =
    poly [ labelVar, tVar, rhoVar ]
        (func
            [ TCon "Label" [ TVar labelVar ]
            , TRecord { fields = [ ( Rep.LVar labelVar, TVar tVar ) ], tail = Rep.RVar rhoVar }
            ]
            (TVar tVar)
        )


{-| `render : Code {} a -> String` — the ONE-WAY door. A typed quote's run-time
value already IS its text (H2 lowers `TypedQuote` to the raw `Staging.quote`
application), so the body is the identity and no trust is spent: the scheme's
only claim is that the value it receives is a `Code`, which is what makes
`render` the sole exit from the index. There is no `String -> Code τ` in the
table, by design.

THE CONTEXT IS `{}` (L1d U2): `render` takes CLOSED code only, so an open
quote — one whose context records a label a reference named — cannot reach text
until a binder has removed every label the context holds. That is the whole
soundness claim of the binder, expressed where it can be checked: the unifier's
refusal, not a convention.
-}
renderScheme : Scheme
renderScheme =
    poly [ tVar ] (func [ tCode closedCodeContext (TVar tVar) ] tString)


{-| `codeOfInt : Int -> Code ρ Int` — the SOUND lift, POLY in the context
(L1d U2): a printed literal needs no label from anywhere, so the same value
lives under any context a quote happens to carry. The body prints the literal
(`Prelude.fromInt`), so the text it answers re-parses as the same Int: the
template it is spliced into is well-typed BY CONSTRUCTION, which is why this
lift needs no precondition and no negative row of its own (an ill-typed splice
is refused by the ordinary `Code τ'` rule).
-}
codeOfIntScheme : Scheme
codeOfIntScheme =
    poly [ ctxVar ] (func [ tInt ] (tCode (TVar ctxVar) tInt))


tCode : Type -> Type -> Type
tCode ctx t =
    TCon "Code" [ ctx, t ]


-- The vars the two schemes quantify over: `KLabel` is what makes `Label l`'s
-- argument a label and the row's head field a label VARIABLE, `KRow` the tail,
-- `KType` the ordinary value type (and a `Code`'s CONTEXT index).
labelVar : Rep.VarId
labelVar =
    Rep.var 0 KLabel FNone


tVar : Rep.VarId
tVar =
    Rep.var 1 KType FNone


rhoVar : Rep.VarId
rhoVar =
    Rep.var 2 KRow FNone


ctxVar : Rep.VarId
ctxVar =
    Rep.var 3 KType FNone


{-| THE BUILTIN TYPE-CONSTRUCTOR ARITIES (A5, plan §1 D4). A type constructor's
KIND is `KArrow^n KType KType` with `n` its arity — `List : Type -> Type`,
`Result : Type -> Type -> Type` — and the arity of a name the unit did not
declare itself is not in `Env`'s per-file kind table, so this is where it comes
from.

DECLARED here in U1, CONSUMED from U2: the declaration seat (`kindOfAnn`) reads
it to refuse a KNOWN constructor applied at the wrong arity at a constructor-
variable position (`given fm : Functor Map`). An unknown name gets no row — and
in U2 that is a REFUSAL, never a default, which is what keeps `Functor Foreign`
from being admitted at a use site with someone else's message.

ARITY 0 is a ROW, not an omission: the primitive value types are `TCon`s with
no parameters (`Rep.tInt` is `TCon "Int" []`), so a table that omitted them
would call every `Int` an unknown name. That matters because the same table is
the unifier's KIND channel for a value-type variable (`Unify.kindAdmitsBinding`
KType arm): a name the table does not know is REFUSED there (fail-closed), and
the refusal is only sound over a table COMPLETE for every spelling the
converter can emit — the declared types (`Env.ctorArities`, qualified), the
builtin constructors (`List` …), the opaque VM types (`Stream`, `JsArray`, no
declaring unit: JsArray/Array are trusted-skipped), the `.mid` export's `Word`
opaque (a `word` atom's scheme is a bare `TCon "Word" []`,
`Mid.QbeModule.otyToElm`) and the primitives.
-}
typeConstructorArities : Dict String Int
typeConstructorArities =
    Dict.fromList
        [ ( "List", 1 )
        , ( "Maybe", 1 )
        , ( "Result", 2 )
        , ( "Array", 1 )
        , ( "Dict", 2 )
        , ( "Set", 1 )
        , ( "Code", 2 )
        , ( "Label", 1 )
        , ( "Stream", 0 )
        , ( "JsArray", 1 )
        , ( "Word", 0 )
        , ( "Int", 0 )
        , ( "Float", 0 )
        , ( "Bool", 0 )
        , ( "Char", 0 )
        , ( "String", 0 )
        , ( "()", 0 )
        , ( "Never", 0 )
        ]


{-| Is a qualified function name's body trusted (skipped by the checker)?
-}
isTrusted : String -> Bool
isTrusted name =
    List.member name trustedBodies



-- ======================= OPERATORS =======================


operatorSchemes : Dict String Scheme
operatorSchemes =
    Dict.fromList
        [ ( "+", flexBinop FNumber )
        , ( "-", flexBinop FNumber )
        , ( "*", flexBinop FNumber )
        , ( "//", mono (func [ tInt, tInt ] tInt) )
          -- L1: `^` is Int -> Int -> Int (the runtime prim `Rt.pow`), NOT the
          -- Elm `number` surface: exponentiation of a Float has no seat that
          -- reads it, and Int-only is what the design decides.
        , ( "^", mono (func [ tInt, tInt ] tInt) )
        , ( "/", mono (func [ tFloat, tFloat ] tFloat) )
        , ( "<", cmpOp )
        , ( "<=", cmpOp )
        , ( ">", cmpOp )
        , ( ">=", cmpOp )
        , ( "==", eqOp )
        , ( "/=", eqOp )
        , ( "&&", mono (func [ tBool, tBool ] tBool) )
        , ( "||", mono (func [ tBool, tBool ] tBool) )
        , ( "++", flexBinop FAppendable )
        , ( "::", consOp )

        -- Pipe conveniences (Lower lowers `x |> f a` to `f a x`): typed here
        -- so the checker and the lowerer agree on the same surface.
        , ( "|>", pipeRight )
        , ( "<|", pipeLeft )
        ]


-- a -> a -> a with the given flex marker on the (single) variable.
flexBinop : Flex -> Scheme
flexBinop flex =
    let
        v =
            Rep.var 0 KType flex
    in
    poly [ v ] (func [ TVar v, TVar v ] (TVar v))


-- comparable -> comparable -> Bool
cmpOp : Scheme
cmpOp =
    let
        v =
            Rep.var 0 KType FComparable
    in
    poly [ v ] (func [ TVar v, TVar v ] tBool)


-- a -> a -> Bool (structural equality).  The VM's `=` prim is DEEP (cons
-- trees, ADT vectors, records, tuples), so `==`/`/=` are unrestricted here:
-- real Elm's comparable constraint on `==` cannot be expressed without
-- constructor info, and the compiler's own source compares ADT values
-- (`Flex`/`Kind` markers) that the comparable walker rejects.
eqOp : Scheme
eqOp =
    poly [ a ] (func [ TVar a, TVar a ] tBool)


-- a -> List a -> List a
consOp : Scheme
consOp =
    let
        v =
            Rep.var 0 KType FNone
    in
    poly [ v ] (func [ TVar v, tList (TVar v) ] (tList (TVar v)))


-- a -> (a -> b) -> b  (forward pipe `|>`)
pipeRight : Scheme
pipeRight =
    poly [ a, b ] (func [ TVar a, TFun (TVar a) (TVar b) ] (TVar b))


-- (a -> b) -> a -> b  (backward pipe `<|`)
pipeLeft : Scheme
pipeLeft =
    poly [ a, b ] (func [ TFun (TVar a) (TVar b), TVar a ] (TVar b))



-- ======================= PRIM WRAPPERS =======================


-- Every alias-table row that targets a PRIM WRAPPER global ("<prim>.curried")
-- gets a scheme here, keyed by PRIM name.  Rows targeting Prelude/Runtime
-- globals are absent (they resolve via the merged env).
primWrapperSchemes : Dict String Scheme
primWrapperSchemes =
    Dict.fromList
        [ ( "cn", mono (func [ tString, tString ] tString) )
        , ( "repeat", mono (func [ tInt, tString ] tString) )

        -- perf U1: the linear join — separator then the list of pieces, the
        -- same argument order as String.join (Prelude.join's trusted body).
        , ( "joinPrim", mono (func [ tString, tList tString ] tString) )

        -- String.toFloat's conversion seat (libc strtod): the Elm side
        -- validates the grammar, so the scheme is total over the prim.
        , ( "strToFloat", mono (func [ tString ] tFloat) )

        -- THE `Basics` FLOAT KERNEL (float-kernel unit).  These are the
        -- PRIM WRAPPERS' schemes, so they are the elm/core signatures
        -- verbatim: the twelve float-returning seats are Float -> Float
        -- (logBase/atan2 Float -> Float -> Float), the four Int-returning
        -- seats Float -> Int, and the two predicates Float -> Bool.  The
        -- Prelude's own basics* bindings carry the same signatures, which is
        -- what the TRUSTED bodies are checked against.
        , ( "sqrt", mono (func [ tFloat ] tFloat) )
        , ( "log", mono (func [ tFloat ] tFloat) )
        , ( "logBase", mono (func [ tFloat, tFloat ] tFloat) )
        , ( "sin", mono (func [ tFloat ] tFloat) )
        , ( "cos", mono (func [ tFloat ] tFloat) )
        , ( "tan", mono (func [ tFloat ] tFloat) )
        , ( "asin", mono (func [ tFloat ] tFloat) )
        , ( "acos", mono (func [ tFloat ] tFloat) )
        , ( "atan", mono (func [ tFloat ] tFloat) )
        , ( "atan2", mono (func [ tFloat, tFloat ] tFloat) )
        , ( "round", mono (func [ tFloat ] tInt) )
        , ( "floor", mono (func [ tFloat ] tInt) )
        , ( "ceiling", mono (func [ tFloat ] tInt) )
        , ( "truncate", mono (func [ tFloat ] tInt) )
        , ( "isNaN", mono (func [ tFloat ] tBool) )
        , ( "isInfinite", mono (func [ tFloat ] tBool) )
        , ( "c-strlen", mono (func [ tString ] tInt) )

        -- DUAL STRING: the code-point seats (runtime.mid's cp-length /
        -- cp-index / cp-slice).  The Elm level spells them through the
        -- Prelude's String.* bodies; these schemes type those bodies.
        , ( "cp-length", mono (func [ tString ] tInt) )
        , ( "cp-index", mono (func [ tString, tInt ] tInt) )
        , ( "cp-slice", mono (func [ tInt, tInt, tString ] tString) )
        , ( "bitwise-and", mono (func [ tInt, tInt ] tInt) )
        , ( "bitwise-or", mono (func [ tInt, tInt ] tInt) )
        , ( "bitwise-xor", mono (func [ tInt, tInt ] tInt) )
        , ( "bitwise-not", mono (func [ tInt ] tInt) )
        , ( "bitwise-shift-left", mono (func [ tInt, tInt ] tInt) )
        , ( "bitwise-shift-right", mono (func [ tInt, tInt ] tInt) )
        , ( "bitwise-shift-right-zf", mono (func [ tInt, tInt ] tInt) )

        -- Stream I/O.  `Stream` is an opaque VM type with no Elm declaration;
        -- open can also yield `false` at runtime (trusted lie: Stream only).
        , ( "write-byte", mono (func [ tInt, stream ] tInt) )
        , ( "read-byte", mono (func [ stream ] tInt) )
        , ( "read-file-as-string", mono (func [ tString ] tString) )
        , ( "open", mono (func [ tString, tString ] stream) )
        , ( "close", mono (func [ stream ] tUnit) )
        , ( "shen.str->bytes", mono (func [ tString ] (tList tInt)) )
        , ( "shen.bytes->string", mono (func [ tList tInt ] tString) )

        -- Vector prims (the JsArray substitute).  UNIFORM-poly lies: the VM
        -- vector also stores the element count in slot 0 (an Int), so the
        -- JsArray/Array units will likely need trusted-skip at S6 (plan R2).
        , ( "absvector", poly [ a ] (func [ tInt ] (jsArray (TVar a))) )
        , ( "<-address", poly [ a ] (func [ jsArray (TVar a), tInt ] (TVar a)) )
        , ( "address->", poly [ a ] (func [ jsArray (TVar a), tInt, TVar a ] (jsArray (TVar a))) )

        -- substring(str, start, len), clamped — but the wrapper
        -- (Lower.Module.substringWrapperEntry) permutes to String.sliceLen's
        -- SOURCE order, so the visible spelling is start -> len -> str
        -- (deliberately NOT real Elm's (start, end) String.slice).
        , ( "substring", mono (func [ tInt, tInt, tString ] tString) )

        -- Process execution.  exec-plan takes/returns a tagged list; intern is
        -- a trusted lie (returns a VM symbol typed as String).  Inert by
        -- construction: its only call sites are TRUSTED bodies (Prelude.
        -- removeFieldImpl, Runtime.tStr/tNum/tSym/tNil/tCons), which the
        -- checker skips — so no checked code ever observes the symbol as a
        -- String.  Kept in the value table only so the scheme is documented
        -- and TestMain can assert it stays stable.
        , ( "exec-plan", poly [ a, b ] (func [ tList (TVar a) ] (tList (TVar b))) )
        , ( "getenv", mono (func [ tString ] tString) )
        , ( "setenv", mono (func [ tString, tString ] tBool) )
        , ( "cd", mono (func [ tString ] tBool) )
        , ( "getcwd", mono (func [ tUnit ] tString) )
        , ( "getpid", mono (func [ tUnit ] tInt) )
        , ( "glob", mono (func [ tString ] (tList tString)) )
        , ( "intern", mono (func [ tString ] tString) )
        , ( "recToChain", poly [ a, b ] (func [ TVar a ] (TVar b) ) )

        -- Structural-compare predicates (Prelude.compare dispatcher).
        , ( "number?", poly [ a ] (func [ TVar a ] tBool) )
        , ( "string?", poly [ a ] (func [ TVar a ] tBool) )
        , ( "cons?", poly [ a ] (func [ TVar a ] tBool) )
        , ( "empty?", poly [ a ] (func [ TVar a ] tBool) )
        , ( "char-code", mono (func [ tString, tInt ] tInt) )

        -- Renders any scalar to a string (floats via values.floatText).
        -- The only call site is the TRUSTED Str.fromFloat, which passes a
        -- Float through the String-typed lie — same pattern as fromInt/cn.
        , ( "str", mono (func [ tString ] tString) )
        ]


-- The alias tables whose rows target prim wrappers (NOT prelude/platform
-- rows, which map to Prelude/Runtime globals).
primAliasTables : List (List ( String, String ))
primAliasTables =
    [ LowerModule.primDotAliases
    , LowerModule.streamPrimAliases
    , LowerModule.vectorPrimAliases
    , LowerModule.processPrimAliases
    , LowerModule.comparePrimAliases
    ]


-- Rows targeting a prim wrapper that have NO scheme here — a drift guard: the
-- TestMain checks assert this is empty (and that the count matches).
uncoveredPrimRows : List ( String, String )
uncoveredPrimRows =
    List.concat primAliasTables
        |> List.filter
            (\( _, target ) ->
                ByteString.endsWith ".curried" target && primSchemeOf target == Nothing
            )


primSchemeOf : String -> Maybe Scheme
primSchemeOf target =
    if ByteString.endsWith ".curried" target then
        Dict.get (ByteString.dropRight 8 target) primWrapperSchemes

    else
        Nothing


-- The full builtin value table: every "<prim>.curried" global key, every prim
-- alias spelling, and removeFieldImpl.
valueTable : Dict String Scheme
valueTable =
    let
        fromPrims =
            Dict.foldl
                (\prim scheme acc -> Dict.insert (prim ++ ".curried") scheme acc)
                Dict.empty
                primWrapperSchemes

        fromAliases =
            List.concat primAliasTables
                |> List.foldl addAliasRow Dict.empty

        removeField =
            Dict.singleton recordRemoveImpl removeFieldImplScheme

        -- LABEL TERMS: the two functions a `Label l` value has.
        labels =
            Dict.fromList
                [ ( labelNameImpl, labelNameScheme )
                , ( getFieldImpl, getFieldScheme )
                ]

        -- THE TYPED ROUTE'S LIFTS (L1c): the exit from `Code τ` and the one
        -- sound value→text lift.
        typedLifts =
            Dict.fromList
                [ ( renderImpl, renderScheme )
                , ( codeOfIntImpl, codeOfIntScheme )
                ]

        -- M6 stdin/stdout pseudo-globals: the lowerer rewrites these bare names
        -- to the VM stream VALUES (`Symbol "*stinput*"` / `Symbol "*stoutput*"`
        -- + `value`); the checker types them as the opaque `Stream`.
        pseudoGlobals =
            Dict.fromList
                [ ( "stdin", mono stream )
                , ( "stdout", mono stream )

                -- M15 argv pseudo-global: argvPrim is a PURE REWRITE TARGET
                -- (no corpus defun — same as stdin/stdout above), but it is
                -- USED APPLIED (`argv () = argvPrim ()`), so its scheme must
                -- be the FUNCTION `() -> List String`: the lowerer rewrites
                -- every reference (value or callee) to a 1-arg thunk reading
                -- the `*argv*` list the driver installs.
                , ( "argvPrim", mono (func [ tUnit ] (tList tString)) )
                ]
    in
    Dict.union fromPrims
        (Dict.union fromAliases
            (Dict.union removeField
                (Dict.union labels (Dict.union typedLifts pseudoGlobals))
            )
        )


addAliasRow : ( String, String ) -> Dict String Scheme -> Dict String Scheme
addAliasRow ( alias, target ) acc =
    case primSchemeOf target of
        Just scheme ->
            Dict.insert alias scheme acc

        Nothing ->
            acc



-- ======================= TRUSTED BODIES =======================


trustedBodies : List String
trustedBodies =
    [ recordRemoveImpl

    -- LABEL TERMS: both walk a record as a raw assoc chain (the same reason as
    -- removeFieldImpl); their call-site schemes are the precise ones above.
    , labelNameImpl
    , getFieldImpl

    -- THE TYPED ROUTE'S LIFTS (L1c): `render`'s body returns the `Code` it was
    -- given (the runtime value IS the text) and `codeOfInt`'s returns a String
    -- where the scheme says `Code Int`; both are the same "the index is not the
    -- representation" lie as the label terms above, and both are discharged by
    -- their schemes at every call site.
    , renderImpl
    , codeOfIntImpl

    -- VM boundary: the body runtime-introspects uniformly-typed VM values;
    -- not expressible in HM.
    , "Prelude.compare"
    , "Prelude.fromInt"
    , "Prelude.stringFromChar"
    , "Prelude.charToCode"
    , "Prelude.charFromCode"

    -- DUAL STRING: the byte-model Char and the code-point Chars built by
    -- slicing are STRINGS at runtime (the checker keeps Char and String
    -- distinct; the VM does not — the same trusted lie as Char.fromCode).
    , "Prelude.byteCharFromCode"
    , "Prelude.stringCpToListGo"
    , "Prelude.stringCpUncons"

    -- `String.split ""` is elm's `List.map (\c -> fromChar c) (toList s)`; at
    -- runtime a Char IS a String, but the checker keeps them distinct.
    , "Prelude.stringCpSplit"
    , "Prelude.stringFromFloat"
    , "Prelude.basicsToFloat"
    , "Str.fromFloat"
    , "Str.countChar"
    , "Runtime.decodeExec"
    , "Runtime.decodeStringList"
    , "Runtime.decodeNumber"
    , "Runtime.decodeString"
    , "Runtime.tStr"
    , "Runtime.tNum"
    , "Runtime.tSym"
    , "Runtime.tNil"
    , "Runtime.tCons"

    -- runTask pattern-matches the 20 Task ctors. With the per-ctor result
    -- annotations (src/Runtime.elm `type Task`), 16 of its 20 branches check
    -- honestly via branch-local result discharge (a ~ (), a ~ String, ...);
    -- FOUR cannot, so the body stays trusted. The count is reproducible
    -- (tools/osier-recount-runTask.sh, temp-copy bisection) and is taken
    -- UNDER a `type x a.` binder: the committed signature has none, and the
    -- per-branch discharge needs the rigid result index. The four:
    --   * `TaskExec`: its payload is typed `a` (the ctor's existential,
    --     absent from the result `Task x ( Int, String, String )`), so
    --     inside the branch `plan : a` is a rigid skolem — but the body
    --     applies `execPlanPrim : List a -> List b` to it, requiring
    --     `a ~ List a` (a rigid violation: "type variable a is rigid ...
    --     cannot be unified with List a"). The runtime value IS a tagged
    --     `List`, but the ctor declares it generically, so this branch is a
    --     dynamic cast HM cannot express. Honest fix = type the payload
    --     `List a` (and the `taskExec` wrapper
    --     `List a -> Task x ( Int, String, String )`), a surface change to
    --     the Task payload, not something the per-ctor result annotations
    --     alone provide.
    --   * `TaskNow`: the body's `Ok 0` number literal hits a flex-marker
    --     conflict before the result discharge fires (literal handling).
    --   * `TaskQuit`: un-annotated nullary ctor; the body's `Ok ()` meets
    --     the abstract index `a` — the generalization the annotation table
    --     deliberately keeps (design, not defect).
    --   * `TaskStat`: the result is a closed record, and the
    --     record-discharge over-approximation refuses any record body.
    -- Kept trusted for those four.
    , "Runtime.runTask"
    ]



-- ======================= HELPERS =======================


-- Build `a1 -> a2 -> ... -> res` (right-nested function type).
func : List Type -> Type -> Type
func args res =
    List.foldr TFun res args


mono : Type -> Scheme
mono t =
    { quantifiers = [], body = t, bound = [] }


poly : List Rep.VarId -> Type -> Scheme
poly qs t =
    { quantifiers = qs, body = t, bound = [] }


-- Fresh ids are per-scheme, so a single shared id-0/id-1 var is fine for every
-- polymorphic scheme (instantiate freshens independently per scheme).
a : Rep.VarId
a =
    Rep.var 0 KType FNone


b : Rep.VarId
b =
    Rep.var 1 KType FNone


stream : Type
stream =
    TCon "Stream" []


jsArray : Type -> Type
jsArray elem =
    TCon "JsArray" [ elem ]


tInt : Type
tInt =
    Rep.tInt


tFloat : Type
tFloat =
    Rep.tFloat


tBool : Type
tBool =
    Rep.tBool


tString : Type
tString =
    Rep.tString


tUnit : Type
tUnit =
    Rep.tUnit


tList : Type -> Type
tList =
    Rep.tList
