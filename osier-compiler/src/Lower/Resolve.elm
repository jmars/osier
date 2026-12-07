module Lower.Resolve exposing
    ( aliasTableFor
    , infixAliases
    , checkAmbiguousImports
    , checkImportShadowing
    , exportedNames
    , preludeModuleName
    , preludeTable
    , platformTable
    , streamPrimAliases
    , vectorPrimAliases
    , processPrimAliases
    , comparePrimAliases
    , primDotAliases
    , moduleAliasTable
    , openTypeModules
    , qualify
    )

-- The SINGLE shared alias-table construction + export enumeration, used by
-- BOTH the lowerer (Lower.Module/Lower.Expr) and the typechecker (Type.Infer /
-- Type.Builtins) so name resolution cannot drift between the two passes.
--
-- These live in their OWN leaf module (not Lower.Module) because Lower.Module
-- must import the typechecker (Type.Check) at S6, and Type.Infer imports this
-- module — putting the tables in Lower.Module would create a module cycle
-- (Lower.Module -> Type.Check -> Type.Infer -> Lower.Module).
--
-- ORDER MATTERS (first-match-wins): SELF rows first — the module's own
-- definitions shadow everything (incl. prelude names) — then user-import expose
-- rows, then the implicit prelude. prim-dot keys are dotted so can go last;
-- the Platform.* conveniences (dotted) + the stream/vector/process/compare prim
-- bare aliases follow.

import Elm.Syntax.Declaration as Declaration
import Elm.Syntax.Exposing as Exposing exposing (Exposing(..))
import Elm.Syntax.Import as Import
import Elm.Syntax.Module as SyntaxModule
import Elm.Syntax.Node as Node exposing (Node(..))
import Lower.Expr as Expr


preludeModuleName : List String
preludeModuleName =
    [ "Prelude" ]


aliasTableFor : List String -> List String -> List (Node Declaration.Declaration) -> List (Node Import.Import) -> List ( String, String )
aliasTableFor modName exported decls imports =
    selfAliases modName exported
        ++ infixAliases modName decls
        ++ importAliases imports
        ++ preludeAliasesFor modName
        ++ primDotAliases
        ++ platformTable
        ++ streamPrimAliases
        ++ vectorPrimAliases
        ++ processPrimAliases
        ++ comparePrimAliases


selfAliases : List String -> List String -> List ( String, String )
selfAliases modName exported =
    List.map (\n -> ( n, qualify modName n )) exported


-- INFIX DECLARATIONS: `infix left 5 (|=) = keeper` makes `a |= b` mean
-- `keeper a b` in THIS module.  The declaration has no body to lower, so the
-- whole of it is one alias row of the shape `import X exposing (name)` already
-- produces — which is what makes BOTH passes agree for free: Lower.Expr tries
-- the row for a dotted/bare token, Type.Infer resolves an operator through the
-- same table, and FromAst emits the App the row names.
--
-- What is NOT read here, deliberately: the DECLARED precedence/associativity.
-- The expression parser carries a FIXED table (src/Elm/Parser/Expression.elm)
-- whose rows already include elm/parser's own `|=` 5 left and `|.` 6 left, so a
-- package that declares the standard precedence gets the standard parse.  A
-- package declaring a precedence the table does not hold parses at the built-in
-- one; that is a parser-level limitation, visible here rather than silent.
--
-- CROSS-MODULE operators are NOT resolved: `import Parser.Advanced exposing
-- ((|=))` yields no row (InfixExpose is skipped), because the row would have to
-- name the DEFINING module's implementation function and that module's infix
-- declarations are not in scope.  Parser.elm declares its own two, so the slice
-- lands without it.
infixAliases : List String -> List (Node Declaration.Declaration) -> List ( String, String )
infixAliases modName decls =
    List.filterMap (infixAlias modName) decls


infixAlias : List String -> Node Declaration.Declaration -> Maybe ( String, String )
infixAlias modName (Node _ decl) =
    case decl of
        Declaration.InfixDeclaration infixDecl ->
            Just ( Node.value infixDecl.operator, qualify modName (Node.value infixDecl.function) )

        _ ->
            Nothing


preludeAliasesFor : List String -> List ( String, String )
preludeAliasesFor modName =
    if modName == preludeModuleName then
        []

    else
        preludeTable


-- The built-in `import Prelude exposing (..)` equivalent: bare short names
-- plus the dotted stdlib spellings, mapping to Prelude's qualified globals.
preludeTable : List ( String, String )
preludeTable =
    [ -- Basics-flavored values/functions
      ( "not", "Prelude.not" )

      -- LABEL TERMS (A7b): the two functions a `Label l` value has. Their
      -- call-site schemes are Type.Builtins' (a `KLabel` quantifier), so the
      -- checker's answer and this resolution must agree on the NAME only.
    , ( "labelName", "Prelude.labelName" )
    , ( "getField", "Prelude.getField" )

      -- THE TYPED ROUTE'S LIFTS (L1c): the exit from `Code τ` and the one sound
      -- value→text lift. Their call-site schemes are Type.Builtins'
      -- (`renderScheme`/`codeOfIntScheme`, which carry the `Code` index), so
      -- the checker's answer and this resolution must agree on the NAME only.
    , ( "render", "Prelude.render" )
    , ( "codeOfInt", "Prelude.codeOfInt" )
    , ( "identity", "Prelude.identity" )
    , ( "always", "Prelude.always" )
    , ( "min", "Prelude.min" )
    , ( "max", "Prelude.max" )
    , ( "clamp", "Prelude.clamp" )
    , ( "modBy", "Prelude.modBy" )
    , ( "compare", "Prelude.compare" )
    , ( "lt", "Prelude.lt" )
    , ( "gt", "Prelude.gt" )
    , ( "le", "Prelude.le" )
    , ( "ge", "Prelude.ge" )
    , ( "eq", "Prelude.eq" )
    , ( "neq", "Prelude.neq" )

    -- Basics' Int->Float widening as a BARE name (elm/parser's `float` uses it
    -- as a value: `{ int = Ok toFloat, ... }`).  Only the dotted
    -- `Basics.toFloat` row existed, and a bare name is not the dotted one.
    , ( "toFloat", "Prelude.basicsToFloat" )

    -- elm/core Basics' Math kernel as BARE names (float-kernel unit): real
    -- Elm imports Basics unqualified, so a ported module writes `sqrt x`,
    -- `round x`, `isNaN x`, `degrees 180` with no import.  One row per
    -- surface name; the dotted `Basics.*` spelling is the same binding
    -- (the dottedRows block below).
    , ( "sqrt", "Prelude.basicsSqrt" )
    , ( "logBase", "Prelude.basicsLogBase" )
    , ( "sin", "Prelude.basicsSin" )
    , ( "cos", "Prelude.basicsCos" )
    , ( "tan", "Prelude.basicsTan" )
    , ( "asin", "Prelude.basicsAsin" )
    , ( "acos", "Prelude.basicsAcos" )
    , ( "atan", "Prelude.basicsAtan" )
    , ( "atan2", "Prelude.basicsAtan2" )
    , ( "round", "Prelude.basicsRound" )
    , ( "floor", "Prelude.basicsFloor" )
    , ( "ceiling", "Prelude.basicsCeiling" )
    , ( "truncate", "Prelude.basicsTruncate" )
    , ( "isNaN", "Prelude.basicsIsNaN" )
    , ( "isInfinite", "Prelude.basicsIsInfinite" )
    , ( "e", "Prelude.basicsE" )
    , ( "pi", "Prelude.basicsPi" )
    , ( "degrees", "Prelude.basicsDegrees" )
    , ( "radians", "Prelude.basicsRadians" )
    , ( "turns", "Prelude.basicsTurns" )

    -- Maybe / Result constructors + conveniences
    , ( "Just", "Prelude.Just" )
    , ( "Nothing", "Prelude.Nothing" )
    , ( "Ok", "Prelude.Ok" )
    , ( "Err", "Prelude.Err" )
    , ( "LT", "Prelude.LT" )
    , ( "EQ", "Prelude.EQ" )
    , ( "GT", "Prelude.GT" )
    , ( "maybeMap", "Prelude.maybeMap" )
    , ( "maybeWithDefault", "Prelude.maybeWithDefault" )
    , ( "resultMap", "Prelude.resultMap" )
    , ( "resultWithDefault", "Prelude.resultWithDefault" )

    -- List functions
    , ( "map", "Prelude.map" )
    , ( "filter", "Prelude.filter" )
    , ( "foldl", "Prelude.foldl" )
    , ( "foldr", "Prelude.foldr" )
    , ( "length", "Prelude.length" )
    , ( "sum", "Prelude.sum" )
    , ( "reverse", "Prelude.reverse" )
    , ( "append", "Prelude.append" )
    , ( "head", "Prelude.head" )
    , ( "tail", "Prelude.tail" )
    , ( "isEmpty", "Prelude.isEmpty" )
    , ( "singleton", "Prelude.singleton" )
    , ( "drop", "Prelude.drop" )
    , ( "take", "Prelude.take" )
    ]
        ++ dottedRows "List."
            [ ( "map", "map" )
            , ( "filter", "filter" )
            , ( "foldl", "foldl" )
            , ( "foldr", "foldr" )
            , ( "length", "length" )
            , ( "sum", "sum" )
            , ( "reverse", "reverse" )
            , ( "append", "append" )
            , ( "head", "maybeHead" )
            , ( "tail", "tail" )
            , ( "isEmpty", "isEmpty" )
            , ( "singleton", "singleton" )
            , ( "drop", "drop" )
            , ( "take", "take" )
            , ( "member", "member" )
            , ( "any", "any" )
            , ( "all", "all" )
            , ( "concat", "concat" )
            , ( "concatMap", "concatMap" )
            , ( "filterMap", "filterMap" )
            , ( "map2", "map2" )
            , ( "indexedMap", "indexedMap" )
            , ( "partition", "partition" )
            , ( "range", "range" )
            , ( "repeat", "repeat" )

            -- S5: elm/core List's two sorts (+ the map3 that Main.elm needs).
            -- `sort` must be STABLE (Array.prototype.sort is, and
            -- Prelude.listMergeSort takes the left element on EQ); map4/map5
            -- have NO call site in src/ and are not added.
            , ( "sort", "listSort" )
            , ( "sortBy", "listSortBy" )
            , ( "map3", "listMap3" )
            ]
        ++ dottedRows ""
            -- ================= DUAL STRING (ledger #1423/#1424) =================
            -- String.* is elm/core's CODE-POINT surface: `length`, `slice`,
            -- `drop*`, `left`/`right` and `indexes` count code points, and
            -- `toList`/`any`/`all`/`filter`/`foldr`/`cons`/`uncons` hand out
            -- one Char per code point (a Char is its UTF-8 sequence, so
            -- `Char.toCode` is the code point and `String.fromChar` encodes).
            --
            -- ByteString.* is OUR byte layer: the same spellings over the byte
            -- prims and the byte bodies (the old String bodies, unchanged).  It
            -- is what the compiler itself uses, so no compiler-internal text
            -- handling pays a UTF-8 walk (owner's rule, chat #673).
            --
            -- The two namespaces share ONE body wherever the answer does not
            -- depend on the model: append, concat/join, repeat, trim*,
            -- words, lines, contains, startsWith/endsWith, fromInt/fromFloat,
            -- toInt/toFloat, fromList, cons, isEmpty.  The split is:
            -- length, slice, dropLeft/Right, left/right, toList, uncons,
            -- split, indexes/indices, replace, any/all/filter/foldr,
            -- toLower/toUpper.  (No String.reverse exists in elm/core and
            -- none is added here; List.reverse is a different function.)
            [ -- ---- String.* : elm/core's code-point surface -------------------
              ( "String.concat", "stringConcat" )
            , ( "String.length", "stringCpLength" )
            , ( "String.join", "join" )
            , ( "String.fromInt", "fromInt" )
            , ( "String.fromChar", "stringFromChar" )
            , ( "String.toList", "stringCpToList" )
            , ( "String.fromList", "stringFromList" )
            , ( "String.slice", "stringCpSlice" )
            , ( "String.dropLeft", "stringCpDropLeft" )
            , ( "String.dropRight", "stringCpDropRight" )
            , ( "String.startsWith", "stringStartsWith" )
            , ( "String.endsWith", "stringEndsWith" )
            , ( "String.fromFloat", "stringFromFloat" )
            , ( "String.toFloat", "stringToFloat" )
            , ( "String.toLower", "stringCpToLower" )
            , ( "String.toUpper", "stringCpToUpper" )
            , ( "String.any", "stringCpAny" )
            , ( "String.cons", "stringCons" )
            , ( "String.foldr", "stringCpFoldr" )
            , ( "Char.toCode", "charToCode" )
            , ( "Char.fromCode", "charFromCode" )
            , ( "Char.isLower", "charIsLower" )
            , ( "Char.isUpper", "charIsUpper" )
            , ( "Char.isAlpha", "charIsAlpha" )
            , ( "Char.isDigit", "charIsDigit" )
            , ( "Char.isOctDigit", "charIsOctDigit" )
            , ( "Char.isHexDigit", "charIsHexDigit" )
            , ( "Char.isAlphaNum", "charIsAlphaNum" )

            -- elm/core String members the elm/parser slice needed (the bare
            -- `isEmpty` in scope is the LIST one, so the dotted form is a row).
            , ( "String.isEmpty", "stringIsEmpty" )
            , ( "String.uncons", "stringCpUncons" )

            -- S5: THE REST OF elm/core's String, for the sources outside the
            -- selfhost manifest (TestMain 799 sites, Expand 7, Main 1 —
            -- MEASURED).  The bodies are Prelude.string* and are elm/core
            -- 1.0.5's own definitions; the seat is HERE and not a
            -- core-libs/String.elm because a qualified `String.x` is resolved
            -- by this table first (Mid/FromAst.elm:900-924) and a core-libs
            -- module would not be in any compile's source set (run.js's
            -- CORPUS, NativeMain's coreLibs).
            , ( "String.contains", "stringContains" )
            , ( "String.split", "stringCpSplit" )
            , ( "String.lines", "stringLines" )
            , ( "String.words", "stringWords" )
            , ( "String.indexes", "stringCpIndexes" )
            , ( "String.indices", "stringCpIndexes" )
            , ( "String.trim", "stringTrim" )
            , ( "String.trimLeft", "stringTrimLeft" )
            , ( "String.trimRight", "stringTrimRight" )
            , ( "String.replace", "stringCpReplace" )
            , ( "String.repeat", "stringRepeat" )
            , ( "String.left", "stringCpLeft" )
            , ( "String.right", "stringCpRight" )
            , ( "String.toInt", "stringToInt" )
            , ( "String.all", "stringCpAll" )
            , ( "String.filter", "stringCpFilter" )

            -- ---- ByteString.* : OUR byte layer ------------------------------
            -- Names parallel to String where the elm/core spelling has a byte
            -- reading.  `length`, `append` and `sliceLen` are primDotAliases
            -- below (their bodies ARE the prims); everything else names the
            -- byte body the String rows used before this unit.
            , ( "ByteString.concat", "stringConcat" )
            , ( "ByteString.join", "join" )
            , ( "ByteString.fromInt", "fromInt" )
            , ( "ByteString.fromChar", "stringFromChar" )
            , ( "ByteString.toList", "stringToList" )
            , ( "ByteString.fromList", "stringFromList" )
            , ( "ByteString.slice", "stringByteSlice" )
            , ( "ByteString.dropLeft", "stringDropLeft" )
            , ( "ByteString.dropRight", "stringDropRight" )
            , ( "ByteString.startsWith", "stringStartsWith" )
            , ( "ByteString.endsWith", "stringEndsWith" )
            , ( "ByteString.fromFloat", "stringFromFloat" )
            , ( "ByteString.toFloat", "stringToFloat" )
            , ( "ByteString.toLower", "stringToLower" )
            , ( "ByteString.toUpper", "stringToUpper" )
            , ( "ByteString.any", "stringAny" )
            , ( "ByteString.cons", "stringCons" )
            , ( "ByteString.foldr", "stringFoldr" )
            , ( "ByteString.isEmpty", "stringIsEmpty" )
            , ( "ByteString.uncons", "stringUncons" )
            , ( "ByteString.contains", "stringContains" )
            , ( "ByteString.split", "stringSplit" )
            , ( "ByteString.lines", "stringLines" )
            , ( "ByteString.words", "stringWords" )
            , ( "ByteString.indexes", "stringIndexes" )
            , ( "ByteString.indices", "stringIndexes" )
            , ( "ByteString.trim", "stringTrim" )
            , ( "ByteString.trimLeft", "stringTrimLeft" )
            , ( "ByteString.trimRight", "stringTrimRight" )
            , ( "ByteString.replace", "stringReplace" )
            , ( "ByteString.repeat", "stringRepeat" )
            , ( "ByteString.left", "stringLeft" )
            , ( "ByteString.right", "stringRight" )
            , ( "ByteString.toInt", "stringToInt" )
            , ( "ByteString.all", "stringAll" )
            , ( "ByteString.filter", "stringFilter" )

            -- THE KERNEL SEAT: `import Elm.Kernel.Parser` in a package source is
            -- an import this compiler never validates (there is no Elm.Kernel
            -- machinery at all — MEASURED: zero mentions in src/ and in
            -- runtime.mid), and every call is a DOTTED token.  These seven rows
            -- ARE the seat; the bodies are in Prelude.elm, which states why they
            -- are Elm and not Mid-C (closure argument, tuple results, and
            -- runtime.mid being another lane's file).
            , ( "Elm.Kernel.Parser.chompBase10", "parserChompBase10" )
            , ( "Elm.Kernel.Parser.consumeBase", "parserConsumeBase" )
            , ( "Elm.Kernel.Parser.consumeBase16", "parserConsumeBase16" )
            , ( "Elm.Kernel.Parser.isAsciiCode", "parserIsAsciiCode" )
            , ( "Elm.Kernel.Parser.isSubChar", "parserIsSubChar" )
            , ( "Elm.Kernel.Parser.isSubString", "parserIsSubString" )
            , ( "Elm.Kernel.Parser.findSubString", "parserFindSubString" )
            ]
        ++ dottedRows "Basics."
            [ ( "identity", "identity" )
            , ( "compare", "compare" )
            , ( "lt", "lt" )
            , ( "gt", "gt" )
            , ( "le", "le" )
            , ( "ge", "ge" )
            , ( "eq", "eq" )
            , ( "neq", "neq" )
            , ( "toFloat", "basicsToFloat" )
            , ( "isNaN", "basicsIsNaN" )

            -- THE `Basics` MATH KERNEL, dotted (float-kernel unit).  Every
            -- row names Prelude.basics*; `isNaN` is above because it had a
            -- (constant-False) stub before this unit and its row predates it.
            , ( "sqrt", "basicsSqrt" )
            , ( "logBase", "basicsLogBase" )
            , ( "sin", "basicsSin" )
            , ( "cos", "basicsCos" )
            , ( "tan", "basicsTan" )
            , ( "asin", "basicsAsin" )
            , ( "acos", "basicsAcos" )
            , ( "atan", "basicsAtan" )
            , ( "atan2", "basicsAtan2" )
            , ( "round", "basicsRound" )
            , ( "floor", "basicsFloor" )
            , ( "ceiling", "basicsCeiling" )
            , ( "truncate", "basicsTruncate" )
            , ( "isInfinite", "basicsIsInfinite" )
            , ( "e", "basicsE" )
            , ( "pi", "basicsPi" )
            , ( "degrees", "basicsDegrees" )
            , ( "radians", "basicsRadians" )
            , ( "turns", "basicsTurns" )
            ]


dottedRows : String -> List ( String, String ) -> List ( String, String )
dottedRows prefix rows =
    List.map (\( d, short ) -> ( prefix ++ d, "Prelude." ++ short )) rows


-- Dotted conveniences backed DIRECTLY by curried prim wrappers (see
-- Lower.Module.wrapperEntry): these beat indirection through Prelude functions.
primDotAliases : List ( String, String )
primDotAliases =
    [ -- DUAL STRING: `String.append` is model-neutral (UTF-8 concatenation is
      -- code-point concatenation), so the core spelling keeps the prim.  The
      -- BYTE namespace gets its own rows over the SAME seats — no second body.
      ( "String.append", Expr.wrapperGlobalName "cn" )
    , ( "ByteString.append", Expr.wrapperGlobalName "cn" )
    , ( "ByteString.length", Expr.wrapperGlobalName "c-strlen" )
    , ( "Str.repeat", Expr.wrapperGlobalName "repeat" )
    -- NOTE: this is NOT real Elm's String.slice (start end str) — fx-ui's
    -- substring prim is LENGTH-based, so the byte spelling is sliceLen
    -- (start len str) to keep real-Elm ports from silently mis-slicing.  It is
    -- deliberately NOT an elm/core spelling: the byte layer keeps it, and
    -- `String.slice` is the code-point (start, end) function.
    , ( "String.sliceLen", Expr.wrapperGlobalName "substring" )
    , ( "ByteString.sliceLen", Expr.wrapperGlobalName "substring" )

    -- elm/core Bitwise (Array port support): dotted spellings rewrite to the
    -- curried prim wrappers minted from Expr.primWrappers/unaryPrims.
    , ( "Bitwise.and", Expr.wrapperGlobalName "bitwise-and" )
    , ( "Bitwise.or", Expr.wrapperGlobalName "bitwise-or" )
    , ( "Bitwise.xor", Expr.wrapperGlobalName "bitwise-xor" )
    , ( "Bitwise.complement", Expr.wrapperGlobalName "bitwise-not" )
    , ( "Bitwise.shiftLeftBy", Expr.wrapperGlobalName "bitwise-shift-left" )
    , ( "Bitwise.shiftRightBy", Expr.wrapperGlobalName "bitwise-shift-right" )
    , ( "Bitwise.shiftRightZfBy", Expr.wrapperGlobalName "bitwise-shift-right-zf" )
    ]


-- M6/M7 Platform.*/Cmd.*/Task.*/Io.* conveniences: dotted Elm spellings that
-- rewrite to the self-hosted runtime's qualified globals (Runtime, the
-- auto-injected self-hosted effects module — NOT elm/core's Platform, which
-- would collide at `elm make` time).  Fixtures keep the real-Elm spellings
-- `Platform.worker` / `Cmd.*` / `Task.*` / `Io.*` without importing anything
-- (documented deviation).  `Io.*` is the VM stream-effect namespace (mirrors
-- real Elm's Http.getString/Time.now returning `Task Never a`).
platformTable : List ( String, String )
platformTable =
    [ ( "Platform.worker", "Runtime.worker" )
    , ( "Platform.program", "Runtime.program" )
    , ( "Cmd.none", "Runtime.cmdNone" )
    , ( "Cmd.batch", "Runtime.cmdBatch" )
    , ( "Cmd.map", "Runtime.cmdMap" )
    , ( "Task.succeed", "Runtime.taskSucceed" )
    , ( "Task.fail", "Runtime.taskFail" )
    , ( "Task.map", "Runtime.taskMap" )
    , ( "Task.map2", "Runtime.taskMap2" )
    , ( "Task.andThen", "Runtime.taskAndThen" )
    , ( "Task.onError", "Runtime.taskOnError" )
    , ( "Task.sequence", "Runtime.taskSequence" )
    , ( "Task.perform", "Runtime.taskPerform" )
    , ( "Task.attempt", "Runtime.taskAttempt" )
    , ( "Io.readLine", "Runtime.taskReadLine" )
    , ( "Io.readFile", "Runtime.taskReadFile" )
    , ( "Io.writeString", "Runtime.taskWriteString" )
    , ( "Io.writeFile", "Runtime.taskWriteFile" )
    , ( "Io.exec", "Runtime.taskExec" )
    , ( "Io.getenv", "Runtime.taskGetenv" )
    , ( "Io.setenv", "Runtime.taskSetenv" )
    , ( "Io.cd", "Runtime.taskCd" )
    , ( "Io.getcwd", "Runtime.taskGetcwd" )
    , ( "Io.getpid", "Runtime.taskGetpid" )
    , ( "Io.glob", "Runtime.taskGlob" )
    , ( "Io.now", "Runtime.taskNow" )
    , ( "Io.sleep", "Runtime.taskSleep" )
    , ( "Io.quit", "Runtime.taskQuit" )
    , ( "Io.listDir", "Runtime.taskListDir" )
    , ( "Io.stat", "Runtime.taskStat" )
    , ( "Io.spawn", "Runtime.taskSpawn" )
    , ( "Io.ask", "Runtime.taskAsk" )
    , ( "Io.stdinReady", "Runtime.taskStdinReady" )

    , ( "Plan.str", "Runtime.tStr" )
    , ( "Plan.num", "Runtime.tNum" )
    , ( "Plan.sym", "Runtime.tSym" )
    , ( "Plan.nil", "Runtime.tNil" )
    , ( "Plan.cons", "Runtime.tCons" )
    , ( "Sub.none", "Runtime.subNone" )

    ]


-- M6 stream-prim bare aliases.  The VM prim names are hyphenated/arrowed
-- ("write-byte", "shen.str->bytes") — NOT valid Elm identifiers — so the Elm
-- surface spells them with valid names (writeByte, strToBytes, ...) that
-- rewrite to the curried wrapper globals keyed "<prim>.curried".
streamPrimAliases : List ( String, String )
streamPrimAliases =
    [ ( "writeByte", Expr.wrapperGlobalName "write-byte" )
    , ( "readByte", Expr.wrapperGlobalName "read-byte" )
    , ( "readFilePrim", Expr.wrapperGlobalName "read-file-as-string" )
    , ( "open", Expr.wrapperGlobalName "open" )
    , ( "close", Expr.wrapperGlobalName "close" )
    , ( "strToBytes", Expr.wrapperGlobalName "shen.str->bytes" )
    , ( "bytesToString", Expr.wrapperGlobalName "shen.bytes->string" )

    -- Str.fromFloat: the 1-arg `str` prim renders any scalar (a Float at
    -- this call site) to its decimal text.
    , ( "strPrim", Expr.wrapperGlobalName "str" )

    -- Str.repeat: the 2-arg `repeat` prim (bare alias for the trusted
    -- core-libs/Str.elm body; Str.repeat itself is also a primDotAlias).
    , ( "repeatPrim", Expr.wrapperGlobalName "repeat" )

    -- perf U1: the 2-arg LINEAR join prim (bare alias for Prelude.join's
    -- trusted body — one length walk, ONE buffer, one copy per piece).
    , ( "joinPrim", Expr.wrapperGlobalName "joinPrim" )

    -- DUAL STRING: the bare aliases the Prelude's own bodies call.  The BYTE
    -- side is the c-strlen/substring pair ByteString.* exposes under its
    -- spellings; the CODE-POINT side is the three runtime.mid seats.  Only the
    -- Prelude uses these names.
    , ( "byteLengthPrim", Expr.wrapperGlobalName "c-strlen" )
    , ( "byteSlicePrim", Expr.wrapperGlobalName "substring" )
    , ( "cpLengthPrim", Expr.wrapperGlobalName "cp-length" )
    , ( "cpIndexPrim", Expr.wrapperGlobalName "cp-index" )
    , ( "cpSlicePrim", Expr.wrapperGlobalName "cp-slice" )

    -- String.toFloat's conversion seat: the bare alias Prelude.stringToFloat's
    -- validated body calls (libc strtod, correctly rounded).
    , ( "strToFloatPrim", Expr.wrapperGlobalName "strToFloat" )

    -- THE `Basics` FLOAT KERNEL (float-kernel unit): the bare aliases the
    -- Prelude's TRUSTED basics* bodies call — one prim wrapper each, minted
    -- from Expr.primWrappers/unaryPrims.  `logBasePrim`/`atan2Prim` are the
    -- 2-arg wrappers (Elm's argument order), the rest the 1-arg ones.
    , ( "sqrtPrim", Expr.wrapperGlobalName "sqrt" )
    , ( "logPrim", Expr.wrapperGlobalName "log" )
    , ( "logBasePrim", Expr.wrapperGlobalName "logBase" )
    , ( "sinPrim", Expr.wrapperGlobalName "sin" )
    , ( "cosPrim", Expr.wrapperGlobalName "cos" )
    , ( "tanPrim", Expr.wrapperGlobalName "tan" )
    , ( "asinPrim", Expr.wrapperGlobalName "asin" )
    , ( "acosPrim", Expr.wrapperGlobalName "acos" )
    , ( "atanPrim", Expr.wrapperGlobalName "atan" )
    , ( "atan2Prim", Expr.wrapperGlobalName "atan2" )
    , ( "roundPrim", Expr.wrapperGlobalName "round" )
    , ( "floorPrim", Expr.wrapperGlobalName "floor" )
    , ( "ceilingPrim", Expr.wrapperGlobalName "ceiling" )
    , ( "truncatePrim", Expr.wrapperGlobalName "truncate" )
    , ( "isNaNPrim", Expr.wrapperGlobalName "isNaN" )
    , ( "isInfinitePrim", Expr.wrapperGlobalName "isInfinite" )
    ]


-- Vector-prim bare aliases (elm/core Array port): the JsArray substitute
-- module spells the VM vector prims with valid Elm identifiers that rewrite
-- to the curried wrapper globals keyed "<prim>.curried".
vectorPrimAliases : List ( String, String )
vectorPrimAliases =
    [ ( "vectorMake", Expr.wrapperGlobalName "absvector" )
    , ( "vectorGet", Expr.wrapperGlobalName "<-address" )
    , ( "vectorSet", Expr.wrapperGlobalName "address->" )
    ]


-- M8 process-prim bare aliases: the VM prim names are hyphenated ("exec-plan",
-- "getenv", ...) — some are valid Elm identifiers (cd/getenv/getpid/glob/intern)
-- but none is a `binaryPrims`/`unaryPrims` row, so the Runtime spells them with
-- camelCase names that rewrite to the curried wrapper globals keyed
-- "<prim>.curried".  `intern` backs the Plan.* tagged-value builders.
processPrimAliases : List ( String, String )
processPrimAliases =
    [ ( "execPlanPrim", Expr.wrapperGlobalName "exec-plan" )
    , ( "getenvPrim", Expr.wrapperGlobalName "getenv" )
    , ( "setenvPrim", Expr.wrapperGlobalName "setenv" )
    , ( "cdPrim", Expr.wrapperGlobalName "cd" )
    , ( "getcwdPrim", Expr.wrapperGlobalName "getcwd" )
    , ( "getpidPrim", Expr.wrapperGlobalName "getpid" )
    , ( "globPrim", Expr.wrapperGlobalName "glob" )
    , ( "intern", Expr.wrapperGlobalName "intern" )
    , ( "recToChain", Expr.wrapperGlobalName "recToChain" )
    ]


-- Structural-compare prim aliases: the Elm-level type predicates + byte-index
-- prim the Prelude.compare dispatcher is built from (elm/core Basics parity).
-- Bare names, appended to EVERY unit's alias table (incl. the Prelude itself —
-- preludeAliasesFor excludes only the preludeTable rows there), so `isNumber`
-- etc. resolve to the curried prim wrappers in any module.  charCode is the
-- 2-arg wrapper: param1 = STRING, param2 = index (the prim pops the string
-- first) -> call it `charCode str idx`; returns the byte at idx or -1.
comparePrimAliases : List ( String, String )
comparePrimAliases =
    [ ( "isNumber", Expr.wrapperGlobalName "number?" )
    , ( "isString", Expr.wrapperGlobalName "string?" )
    , ( "isCons", Expr.wrapperGlobalName "cons?" )
    , ( "isNil", Expr.wrapperGlobalName "empty?" )
    , ( "charCode", Expr.wrapperGlobalName "char-code" )
    ]


-- User imports -> bare-token alias rows (explicit exposing lists only).
importAliases : List (Node Import.Import) -> List ( String, String )
importAliases imports =
    List.concatMap importAlias imports


importAlias : Node Import.Import -> List ( String, String )
importAlias (Node _ imp) =
    let
        target =
            Node.value imp.moduleName

        qualified n =
            ByteString.join "." (target ++ [ n ])
    in
    -- Plain `import X` / `import X as Y` need NO rows: qualified references
    -- (X.f / Y.f — Y the alias spelling) resolve via globals-membership,
    -- because dotted tokens are tried verbatim against the merged table.
    -- (LIMITATION, fine for the M3 gate: `import X as Y exposing (..)`'s
    -- bare names are not enumerable without a cross-module export pass.)
    case imp.exposingList of
        Just (Node _ exp) ->
            case exp of
                All _ ->
                    -- Minimal-M3 limitation: unenumerable without a
                    -- cross-module export pass (use explicit lists).
                    []

                Explicit items ->
                    List.concatMap (exposeAlias qualified) items

        Nothing ->
            []


exposeAlias : (String -> String) -> Node Exposing.TopLevelExpose -> List ( String, String )
exposeAlias mkQualified (Node _ item) =
    case item of
        Exposing.InfixExpose _ ->
            []

        Exposing.FunctionExpose n ->
            [ ( n, mkQualified n ) ]

        Exposing.TypeOrAliasExpose n ->
            [ ( n, mkQualified n ) ]

        Exposing.TypeExpose { name } ->
            -- Listed type: expose the type name bare; its constructors ride
            -- along implicitly under the SAME spelling Elm uses for nullary
            -- tags (minimal semantics: unknown names still error naturally).
            [ ( name, mkQualified name ) ]


-- The import-shadowing footgun, made loud: a top-level definition whose name
-- ALSO appears as a bare name in some explicit `exposing` list.  Self alias
-- rows carry only the module's EXPOSED names, so a same-named def that the
-- module does not itself export is silently hidden by the import row — every
-- bare use then resolves to the IMPORTED function (the widget-demo crash that
-- looked like a host segfault).  Real Elm rejects the clash at compile time;
-- so do we.  Uses importAliases (explicit exposing rows ONLY) — never
-- preludeTable, which core-libs are MEANT to shadow.
checkImportShadowing : List String -> List (Node Import.Import) -> Result String ()
checkImportShadowing defined imports =
    let
        bareNames =
            List.concatMap
                (\((Node _ imp) as node) ->
                    List.map (\( bare, _ ) -> ( bare, ByteString.join "." (Node.value imp.moduleName) ))
                        (importAlias node)
                )
                imports
    in
    findShadowClash bareNames defined


findShadowClash : List ( String, String ) -> List String -> Result String ()
findShadowClash bareNames names =
    case names of
        [] ->
            Ok ()

        name :: rest ->
            case List.filter (\( bare, _ ) -> bare == name) bareNames of
                ( _, fromModule ) :: _ ->
                    Err
                        ("the name `"
                            ++ name
                            ++ "` is both a top-level definition and imported via `exposing` from "
                            ++ fromModule
                            ++ "; remove it from the import's exposing list (real Elm rejects this)"
                        )

                [] ->
                    findShadowClash bareNames rest


-- The ambiguous-import footgun, made loud: the SAME bare name exposed
-- explicitly by TWO DIFFERENT modules (`import A exposing (foo)` + `import B
-- exposing (foo)`).  importAliases rows are first-match-wins, so today the
-- later row is silently dead and every bare use resolves to whichever module
-- came first — real Elm rejects the ambiguity outright.  Same-module repeats
-- (`import A exposing (foo)` twice) are NOT ambiguous and stay allowed.
checkAmbiguousImports : List (Node Import.Import) -> Result String ()
checkAmbiguousImports imports =
    let
        bareNames =
            List.concatMap
                (\((Node _ imp) as node) ->
                    List.map (\( bare, _ ) -> ( bare, ByteString.join "." (Node.value imp.moduleName) ))
                        (importAlias node)
                )
                imports
    in
    findAmbiguousClash bareNames


findAmbiguousClash : List ( String, String ) -> Result String ()
findAmbiguousClash names =
    case names of
        [] ->
            Ok ()

        ( name, fromModule ) :: rest ->
            case List.filter (\( bare, mod ) -> bare == name && mod /= fromModule) rest of
                ( _, otherModule ) :: _ ->
                    Err
                        ("the name `"
                            ++ name
                            ++ "` is imported via `exposing` from two different modules: "
                            ++ fromModule
                            ++ " and "
                            ++ otherModule
                            ++ "; qualify it at use sites (real Elm rejects ambiguous imports)"
                        )

                [] ->
                    findAmbiguousClash rest


-- The exported-name list of a module, honoring its exposing clause:
--   exposing (..)        -> everything (functions + ctors)
--   exposing (a, T(..))  -> filtered to what the module actually defines
exportedNames : Node SyntaxModule.Module -> List String -> List String
exportedNames (Node _ modDef) defined =
    let
        pick names =
            List.filter (\n -> List.member n defined) names
    in
    case SyntaxModule.exposingList modDef of
        All _ ->
            defined

        Explicit items ->
            List.concatMap
                (\(Node _ item) ->
                    case item of
                        Exposing.InfixExpose _ ->
                            []

                        Exposing.FunctionExpose n ->
                            pick [ n ]

                        Exposing.TypeOrAliasExpose n ->
                            pick [ n ]

                        Exposing.TypeExpose { name } ->
                            pick [ name ]
                )
                items


qualify : List String -> String -> String
qualify modName name =
    ByteString.join "." (modName ++ [ name ])


-- import X as Y: qualified VALUE references `Y.f` resolve to `X.f`.  Returns
-- (alias-spelling, real-module-dotted) pairs, used by the lowerer
-- (Lower.Expr.resolveName) and the checker (Type.Infer.resolveScheme) so an
-- import alias works with ZERO per-member registration (the real module's
-- globals are keyed by its true name).
moduleAliasTable : List (Node Import.Import) -> List ( String, String )
moduleAliasTable imports =
    moduleAliasHelp imports []


moduleAliasHelp : List (Node Import.Import) -> List ( String, String ) -> List ( String, String )
moduleAliasHelp imports acc =
    case imports of
        [] ->
            List.reverse acc

        (Node _ imp) :: rest ->
            case imp.moduleAlias of
                Just (Node _ aliasSegs) ->
                    moduleAliasHelp rest
                        (( ByteString.join "." aliasSegs, ByteString.join "." (Node.value imp.moduleName) ) :: acc)

                Nothing ->
                    moduleAliasHelp rest acc


-- The modules imported with an OPEN type expose (`T(..)`): their type
-- CONSTRUCTORS are in scope as bare names.  Enumerating a type's constructors
-- needs a cross-module export pass (the documented minimal-M3 limitation), so
-- instead the caller resolves a bare name against `M.name` for each such
-- module (globals/env membership).  `T` (closed) exposes only the type name
-- itself, already handled by importAliases.
openTypeModules : List (Node Import.Import) -> List (List String)
openTypeModules imports =
    List.filterMap openTypeModule imports


openTypeModule : Node Import.Import -> Maybe (List String)
openTypeModule (Node _ imp) =
    case imp.exposingList of
        Just (Node _ (Exposing.Explicit items)) ->
            if List.any exposesOpenType items then
                Just (Node.value imp.moduleName)

            else
                Nothing

        _ ->
            Nothing


exposesOpenType : Node Exposing.TopLevelExpose -> Bool
exposesOpenType (Node _ item) =
    case item of
        Exposing.TypeExpose { open } ->
            open /= Nothing

        _ ->
            False
