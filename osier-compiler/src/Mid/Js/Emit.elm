module Mid.Js.Emit exposing (emitProgram)

-- Mid.Js.Emit — `Mid.Ir` -> JavaScript text (JS-backend U1 spike,
-- handoff-jsbackend).
--
-- THIS IS A SECOND CONSUMER OF THE SAME TREE, exactly what `Mid.Ir`'s header
-- anticipates.  It replaces `Mid.Qbe.Lower` + `Mid.Qbe.Print`, nothing above
-- them: parse/check/FromAst orchestration stays shared, so both backends
-- compile the SAME program (`Mid.JsModule`).
--
-- WHAT TRANSFERS FROM THE ELM COMPILER'S OWN EMITTED JS
-- (`osier-compiler/compiler.js`, the plan's §1 crib):
--   * an ARITY-TAGGED closure — a JS function value carries its arity in `.a`;
--     `$app` dispatches on it (saturated -> call, under -> partial closure,
--     over -> call then apply the rest), the crib's F2..F9/A2..A9 idiom;
--   * a ctor value is a plain JS object carrying its tag (`{ c: "Tag", _0: .. }`);
--   * plain `function`/`var` bodies with no manual scope or root bookkeeping.
-- WHAT DOES NOT: lambda lifting / closure conversion.  `Mid.Ir` is ALREADY
-- closure-converted (one defun per lambda, unique Int binder ids, n-ary `App`
-- with saturation visible), so a `Lam` becomes a JS function literal and a
-- `Var` becomes the binder's `v<id>` — there is no conversion pass here.
--
-- THE VALUE REPRESENTATION (val arm only — the word arm refuses in run.js and
-- never reaches this module).  F1's decision, DECIDED in the plan review:
--   * `Int` and `Float` -> JS numbers (double).  An Int outside 2^53 is a
--     LOUD emit-time refusal (`LNumberBig`); the runtime's i64 WRAP
--     (2^63-1 + 1 -> -2^63) is a RECORDED GAP — the parked BigInt unit owns it.
--   * `String` -> a JS string.  DIVERGENCE, recorded: the Mid runtime is
--     BYTE-addressed UTF-8 and a JS string is UTF-16, so a non-ASCII byte
--     length or a byte index differs; no string seat is ported in U1 (plan
--     F7/F8 exclude the non-ASCII rows from the js arm until byte-array
--     strings land).
--   * `Symbol` -> `{ $sym: "text" }` (the runtime interns symbols, so equality
--     is text equality); `Bool` -> a JS boolean; ADT/record/list values are
--     the `{ c: <tag>, _0 .. }` objects the crib uses (U2 ports them).
-- GC: none, deliberately.  The JS collector is precise and moving, so heap
-- objects are ordinary JS objects and there are no root slots to maintain —
-- the QBE backend's crux 2 (docs/qbe-backend.md:137) does not exist here.
--
-- WHAT REFUSES LOUDLY (a compile error naming the construct, never half-emitted
-- code — the same discipline as `Mid.Qbe.Lower`'s header):
--   * every IR constructor U1's fixture does not need: `Case`, `Con`, `Tup`,
--     `RecordLit`, `RecordGet`, `RecordUpdate`, `ListLit`, `Loop`, `Break`,
--     `Continue`, and every `Unsafe` (raw) node.  U2 owns them;
--   * every `PrimApp` prim beyond the numeric two-operand set below;
--   * `LNumberBig`;
--   * a destructuring `Let`;
--   * a non-0-arity entry (the U1 driver calls the entry with no arguments).
-- TAIL CALLS ARE NOT PORTED (plan §4, U3): a tail call is an ordinary JS call
-- here, so a deep self-tail grows the JS stack.  The natdepth guard and the
-- self-tail `while` rewrite are U3's.

import Dict exposing (Dict)
import Mid.Ir exposing (Binder, Defun, Exp(..), Lambda, LetBinder(..), Lit(..))


-- ============================ ENTRY ============================


{-| Emit ONE JavaScript program: the defuns `reach` selected (in reachability
order — determinism is the plan's risk (iv): nothing here reads a `Dict`'s
iteration order), then the driver line that calls the entry and prints its
result through `$show`.

The result is `Err` on the FIRST construct this slice cannot lower, and no text
is produced — a partial module would be the silent miscompile this package
refuses.
-}
emitProgram : List Defun -> String -> Result String String
emitProgram defuns entryKey =
    let
        arities =
            Dict.fromList (List.map (\d -> ( d.key, defunArity d )) defuns)
    in
    case sequence (List.map (emitDefun arities) defuns) of
        Err msg ->
            Err msg

        Ok bodies ->
            Result.map
                (\driver ->
                    String.join "\n"
                        (List.concat [ header defuns entryKey, shim, bodies, [ driver, "" ] ])
                )
                (entryDriver arities entryKey)


defunArity : Defun -> Int
defunArity d =
    case d.value of
        Lam l ->
            List.length l.params

        _ ->
            0


entryDriver : Dict String Int -> String -> Result String String
entryDriver arities entryKey =
    case Dict.get entryKey arities of
        Nothing ->
            Err ("js: unknown global referenced: " ++ entryKey)

        Just 0 ->
            Ok
                ("// the driver: call the entry (arity 0) and print its value —"
                    ++ " `$show` names the tags it covers.\nprocess.stdout.write($show("
                    ++ jsName entryKey
                    ++ "()) + \"\\n\");"
                )

        Just n ->
            Err
                ("js: the U1 driver calls only a 0-arity entry; "
                    ++ entryKey
                    ++ " has arity "
                    ++ String.fromInt n
                    ++ " (argument staging is U2's)"
                )



-- ============================ DEFUNS ============================


emitDefun : Dict String Int -> Defun -> Result String String
emitDefun arities d =
    case d.value of
        Lam l ->
            Result.map
                (\body ->
                    "function "
                        ++ jsName d.key
                        ++ "("
                        ++ String.join ", " (List.map paramName l.params)
                        ++ ") {\n  return "
                        ++ body
                        ++ ";\n}\n"
                        ++ jsName d.key
                        ++ ".a = "
                        ++ String.fromInt (List.length l.params)
                        ++ ";"
                )
                (emitExp arities l.body)

        _ ->
            Err ("js: defun " ++ d.key ++ " is not a Lam")


paramName : Binder -> String
paramName b =
    "v" ++ String.fromInt b.id



-- ============================ EXPRESSIONS ============================
-- Every expression is emitted as a JS EXPRESSION.  Control flow that needs
-- statements (`If`, `Let`) becomes an immediately invoked function expression,
-- which is why no emission position has to be tracked here: there is no
-- tail-call machinery in U1 for a position to matter to, so `NoTail` is
-- transparent.


emitExp : Dict String Int -> Exp -> Result String String
emitExp arities exp =
    case exp of
        Lit lit ->
            emitLit lit

        Var id ->
            Ok ("v" ++ String.fromInt id)

        GRef ref ->
            if Dict.member ref.key arities then
                Ok (jsName ref.key)

            else
                Err ("js: unknown global referenced: " ++ ref.key)

        Lam l ->
            emitLam arities l

        NoTail inner ->
            emitExp arities inner

        App app ->
            case emitArgs arities app.args of
                Err msg ->
                    Err msg

                Ok argsText ->
                    case app.fn of
                        -- A `GRef` applied at exactly its arity is a DIRECT JS
                        -- call: no `$app` dispatch for a statically-known
                        -- callee.  Every other callee shape dispatches.
                        GRef ref ->
                            if Dict.get ref.key arities == Just (List.length app.args) then
                                Ok (jsName ref.key ++ "(" ++ argsText ++ ")")

                            else
                                Result.map
                                    (\fnText -> "$app(" ++ fnText ++ ", [" ++ argsText ++ "])")
                                    (emitExp arities app.fn)

                        _ ->
                            Result.map
                                (\fnText -> "$app(" ++ fnText ++ ", [" ++ argsText ++ "])")
                                (emitExp arities app.fn)

        PrimApp app ->
            emitPrim arities app.prim app.args

        Let block ->
            emitLet arities block.binders block.body

        If block ->
            Result.map3
                (\c t e ->
                    "(function() { if (("
                        ++ c
                        ++ ") === true) { return "
                        ++ t
                        ++ "; } else { return "
                        ++ e
                        ++ "; } })()"
                )
                (emitExp arities block.cond)
                (emitExp arities block.thenBranch)
                (emitExp arities block.elseBranch)

        ShortAnd block ->
            Result.map2
                (\l r -> "((" ++ l ++ ") === true ? ((" ++ r ++ ") === true) : false)")
                (emitExp arities block.left)
                (emitExp arities block.right)

        ShortOr block ->
            Result.map2
                (\l r -> "((" ++ l ++ ") === true ? true : ((" ++ r ++ ") === true))")
                (emitExp arities block.left)
                (emitExp arities block.right)

        NotEqual block ->
            Result.map2
                (\l r -> "(!$eq(" ++ l ++ ", " ++ r ++ "))")
                (emitExp arities block.left)
                (emitExp arities block.right)

        other ->
            Err
                ("js: "
                    ++ expName other
                    ++ " is not ported to the JS backend yet (U1 ports Lit/Var/GRef/Lam/App/PrimApp/Let/If/ShortAnd/ShortOr/NotEqual; "
                    ++ "each further construct is a later unit's seat — plan §6)"
                )


emitArgs : Dict String Int -> List Exp -> Result String String
emitArgs arities args =
    Result.map (String.join ", ") (sequence (List.map (emitExp arities) args))


emitLam : Dict String Int -> Lambda -> Result String String
emitLam arities l =
    Result.map
        (\body ->
            "(function() { var g = function("
                ++ String.join ", " (List.map paramName l.params)
                ++ ") { return "
                ++ body
                ++ "; }; g.a = "
                ++ String.fromInt (List.length l.params)
                ++ "; return g; })()"
        )
        (emitExp arities l.body)


emitLet : Dict String Int -> List LetBinder -> Exp -> Result String String
emitLet arities binders body =
    case sequence (List.map (letLine arities) binders) of
        Err msg ->
            Err msg

        Ok lines ->
            Result.map
                (\b -> "(function() { " ++ String.join "" lines ++ "return " ++ b ++ "; })()")
                (emitExp arities body)


letLine : Dict String Int -> LetBinder -> Result String String
letLine arities binder =
    case binder of
        LetBind b ->
            Result.map
                (\v -> "var " ++ paramName b.binder ++ " = " ++ v ++ "; ")
                (emitExp arities b.value)

        LetDestruct _ ->
            Err
                ("js: a destructuring Let (`let (a, b) = ..`) is not ported to the JS backend yet "
                    ++ "(it needs the same pattern-match seats `Case` needs; U2)"
                )



-- ============================ PRIMS ============================
-- `PrimApp.args` are in POP order, i.e. `[ lhs, rhs ]` for an infix operator
-- (`Mid.Ir`'s argument-order convention), so the JS operator reads left to
-- right with no reversal.


emitPrim : Dict String Int -> String -> List Exp -> Result String String
emitPrim arities prim args =
    case ( List.length args, sequence (List.map (emitExp arities) args) ) of
        ( 2, Ok [ a, b ] ) ->
            primText prim a b

        ( n, Ok _ ) ->
            Err
                ("js: PrimApp '"
                    ++ prim
                    ++ "' with "
                    ++ String.fromInt n
                    ++ " args is not ported (U1 ports the two-operand numeric prims)"
                )

        ( _, Err msg ) ->
            Err msg


primText : String -> String -> String -> Result String String
primText prim a b =
    case prim of
        "+" ->
            Ok ("(" ++ a ++ " + " ++ b ++ ")")

        "-" ->
            Ok ("(" ++ a ++ " - " ++ b ++ ")")

        "*" ->
            Ok ("(" ++ a ++ " * " ++ b ++ ")")

        -- `//` in the surface language: INTEGER division, truncating toward
        -- zero (the runtime's own integer-division seat).
        "/" ->
            Ok ("$idiv(" ++ a ++ ", " ++ b ++ ")")

        -- `/` in the surface language (the prim is spelled `f/`).
        "f/" ->
            Ok ("(" ++ a ++ " / " ++ b ++ ")")

        "=" ->
            Ok ("$eq(" ++ a ++ ", " ++ b ++ ")")

        "<" ->
            Ok ("(" ++ a ++ " < " ++ b ++ ")")

        "<=" ->
            Ok ("(" ++ a ++ " <= " ++ b ++ ")")

        ">" ->
            Ok ("(" ++ a ++ " > " ++ b ++ ")")

        ">=" ->
            Ok ("(" ++ a ++ " >= " ++ b ++ ")")

        _ ->
            Err
                ("js: PrimApp '"
                    ++ prim
                    ++ "' is not ported to the JS backend yet (U1 ports + - * // / == < <= > >=)"
                )



-- ============================ LITERALS ============================
-- `LNumber` is the host-exact integer (`|n| <= 2^53`) and becomes a JS number
-- literal.  `LNumberBig` is the VALIDATED canonical decimal digits of a
-- literal OUTSIDE that range — a JS double cannot hold it exactly, so this is
-- F1's LOUD refusal, never a silent rounding.


emitLit : Lit -> Result String String
emitLit lit =
    case lit of
        LNumber n ->
            Ok (String.fromInt n)

        LNumberBig digits ->
            Err
                ("js: int literal "
                    ++ digits
                    ++ " exceeds 2^53-1 (the val arm's Int is a JS double; the i64-wrap gap and BigInt are parked — plan F1)"
                )

        LFloat f ->
            Ok (String.fromFloat f)

        LString s ->
            Ok (jsString s)

        LSymbol s ->
            Ok ("{ $sym: " ++ jsString s ++ " }")

        LBoolean b ->
            Ok
                (if b then
                    "true"

                 else
                    "false"
                )



-- ============================ NAMES ============================
-- A defun key is a dotted name ("ApplyTwice.main", "Rt.+", "+.curried"), so it
-- needs a JS identifier.  The mangling is INJECTIVE: [A-Za-z0-9] pass through,
-- `.` becomes `_`, and every other character becomes `_x<code>_`.


jsName : String -> String
jsName key =
    "$" ++ String.concat (List.map jsNameChar (String.toList key))


jsNameChar : Char -> String
jsNameChar c =
    if Char.isAlphaNum c then
        String.fromChar c

    else if c == '.' then
        "_"

    else
        "_x" ++ String.fromInt (Char.toCode c) ++ "_"


jsString : String -> String
jsString s =
    "\"" ++ String.concat (List.map jsStringChar (String.toList s)) ++ "\""


jsStringChar : Char -> String
jsStringChar c =
    case c of
        '"' ->
            "\\\""

        '\\' ->
            "\\\\"

        '\n' ->
            "\\n"

        '\r' ->
            "\\r"

        '\t' ->
            "\\t"

        _ ->
            if Char.toCode c < 32 then
                "\\u" ++ hex4 (Char.toCode c)

            else
                String.fromChar c


hex4 : Int -> String
hex4 n =
    String.fromList
        [ hexDigit (n // 4096)
        , hexDigit (modBy 4096 n // 256)
        , hexDigit (modBy 256 n // 16)
        , hexDigit (modBy 16 n)
        ]


hexDigit : Int -> Char
hexDigit n =
    if n < 10 then
        Char.fromCode (48 + n)

    else
        Char.fromCode (87 + n)



-- ============================ UNPORTED CONSTRUCT NAMES ============================
-- One name per constructor, so a refusal says WHICH construct it met.  The
-- exhaustive `case` is the point: a new `Mid.Ir` constructor fails the build
-- here until a unit decides what it means for the JS backend.


expName : Exp -> String
expName exp =
    case exp of
        Lit _ ->
            "Lit"

        Var _ ->
            "Var"

        GRef _ ->
            "GRef"

        StreamRef _ ->
            "StreamRef"

        Lam _ ->
            "Lam"

        NoTail _ ->
            "NoTail"

        App _ ->
            "App"

        PrimApp _ ->
            "PrimApp"

        Let _ ->
            "Let"

        Case _ ->
            "Case"

        Con con ->
            "Con " ++ con.tag

        Tup _ ->
            "Tup"

        RecordLit _ ->
            "RecordLit"

        RecordGet _ _ ->
            "RecordGet"

        RecordUpdate _ ->
            "RecordUpdate"

        ListLit _ ->
            "ListLit"

        If _ ->
            "If"

        ShortAnd _ ->
            "ShortAnd"

        ShortOr _ ->
            "ShortOr"

        NotEqual _ ->
            "NotEqual"

        Loop _ ->
            "Loop"

        Break ->
            "Break"

        Continue ->
            "Continue"

        Unsafe _ ->
            "an Unsafe (raw) node"



-- ============================ SEQUENCE ============================


sequence : List (Result String a) -> Result String (List a)
sequence results =
    List.foldr (Result.map2 (::)) (Ok []) results



-- ============================ THE HEADER ============================
-- Deterministic text: the entry key, the defun count, and the decisions a
-- reader of the emitted file needs.  No timestamp, no Dict iteration order
-- (the plan's risk (iv)).


header : List Defun -> String -> List String
header defuns entryKey =
    [ "// Generated by the Osier JS backend (Mid.Js.Emit, U1 spike) — DO NOT EDIT."
    , "// entry: "
        ++ entryKey
        ++ " · "
        ++ String.fromInt (List.length defuns)
        ++ " defuns reached from it"
    , "//"
    , "// Value representation: Int and Float are JS numbers (doubles); an Int"
    , "// outside 2^53 is refused at EMIT time, and the runtime's i64 WRAP is a"
    , "// recorded gap (BigInt is a later unit).  String is a JS string — the Mid"
    , "// runtime is BYTE-addressed UTF-8 and a JS string is UTF-16, so a non-ASCII"
    , "// byte length or byte index diverges.  Symbol is {$sym}; Bool is a JS"
    , "// boolean; ADTs/records/lists are {c: <tag>, _0 ..} objects."
    , "// Closures are arity-tagged JS functions (`.a`) applied by $app; tail"
    , "// calls are NOT ported yet (a deep self-tail grows the JS stack — U3)."
    , ""
    ]



-- ============================ THE HOST SHIM ============================
-- Everything a value op needs from the host, inline in the emitted file so
-- `node out.js` is self-contained.  There are NO rawcall seats here yet: U1's
-- fixture reaches no runtime defun (its whole program is its own three
-- defuns), so nothing calls a libc seat — `write`/`malloc`/`libm` and the
-- `Rt.main` effect loop are U2's decision (recorded in the result node).


shim : List String
shim =
    [ "// ============ the JS host shim (U1) ============"
    , "// $app: apply a closure VALUE.  The arity rides on the function object"
    , "// (`.a`), the elm-compiler crib's F2..F9/A2..A9 idiom: saturated -> call,"
    , "// under-applied -> a partial closure whose arity is what is left,"
    , "// over-applied -> call, then apply the rest to the result."
    , "function $app(f, args) {"
    , "  if (typeof f !== 'function' || typeof f.a !== 'number') {"
    , "    throw new Error('js: applied a value that is not a closure');"
    , "  }"
    , "  if (args.length === f.a) { return f.apply(null, args); }"
    , "  if (args.length < f.a) { return $part(f, args); }"
    , "  return $app(f.apply(null, args.slice(0, f.a)), args.slice(f.a));"
    , "}"
    , "function $part(f, args) {"
    , "  var g = function () {"
    , "    var more = Array.prototype.slice.call(arguments);"
    , "    return $app(f, args.concat(more));"
    , "  };"
    , "  g.a = f.a - args.length;"
    , "  return g;"
    , "}"
    , "// $idiv: the surface `//` — integer division truncating toward zero."
    , "function $idiv(a, b) {"
    , "  if (b === 0) { throw new Error('js: integer division by zero'); }"
    , "  return Math.trunc(a / b);"
    , "}"
    , "// $eq: structural equality.  Numbers/strings/booleans compare by value,"
    , "// symbols by their interned text, and tagged objects field by field (the"
    , "// runtime's `Rt.=` walk, over the JS representation instead of the 40-byte"
    , "// one).  Functions compare by identity only."
    , "function $eq(a, b) {"
    , "  if (a === b) { return true; }"
    , "  if (a === null || b === null || typeof a !== 'object' || typeof b !== 'object') { return false; }"
    , "  if (a.$sym !== undefined || b.$sym !== undefined) { return a.$sym === b.$sym; }"
    , "  if (a.c !== b.c) { return false; }"
    , "  var ka = Object.keys(a);"
    , "  var kb = Object.keys(b);"
    , "  if (ka.length !== kb.length) { return false; }"
    , "  for (var i = 0; i < ka.length; i = i + 1) {"
    , "    if (kb.indexOf(ka[i]) < 0) { return false; }"
    , "    if (!$eq(a[ka[i]], b[ka[i]])) { return false; }"
    , "  }"
    , "  return true;"
    , "}"
    , "// $show: what `Rt.printValue` prints, for the value shapes U1 can build."
    , "// A number prints as its digits (the runtime's numText), a string in"
    , "// QUOTES (Rt.pvV's tag-1 arm), a symbol as its text, a boolean lowercase."
    , "// Any other shape is LOUD: this shim must not invent a rendering."
    , "function $show(v) {"
    , "  if (typeof v === 'number') { return String(v); }"
    , "  if (typeof v === 'boolean') { return v ? 'true' : 'false'; }"
    , "  if (typeof v === 'string') { return '\"' + v + '\"'; }"
    , "  if (v !== null && typeof v === 'object' && v.$sym !== undefined) { return v.$sym; }"
    , "  throw new Error('js: printValue: this value shape is not ported to the JS shim yet');"
    , "}"
    , ""
    ]
