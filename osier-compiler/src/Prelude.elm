module Prelude exposing
    ( Order(..)
    , Maybe(..)
    , Result(..)
    , not
    , identity
    , always
    , min
    , max
    , clamp
    , compare
    , lt
    , gt
    , le
    , ge
    , eq
    , neq
    , maybeMap
    , maybeWithDefault
    , resultMap
    , resultWithDefault
    , isEmpty
    , head
    , maybeHead
    , tail
    , singleton
    , reverse
    , map
    , filter
    , foldl
    , foldr
    , append
    , sum
    , concat
    , join
    , fromInt
    , length
    , drop
    , take
    , member
    , any
    , all
    , concatMap
    , filterMap
    , map2
    , indexedMap
    , partition
    , range
    , repeat
    , modBy
    , stringFromChar
    , charToCode
    , charFromCode
    , stringToList
    , stringSlice
    , stringByteSlice
    , stringCpLength
    , stringCpToList
    , stringCpSlice
    , stringCpDropLeft
    , stringCpDropRight
    , stringCpLeft
    , stringCpRight
    , stringCpUncons
    , stringCpAny
    , stringCpAll
    , stringCpFilter
    , stringCpFoldr
    , stringCpToLower
    , stringCpToUpper
    , stringCpSplit
    , stringCpIndexes
    , stringCpReplace
    , stringDropLeft
    , stringDropRight
    , stringStartsWith
    , stringEndsWith
    , stringFromFloat
    , stringFromList
    , stringToLower
    , stringToUpper
    , stringAny
    , stringCons
    , stringFoldr
    , charIsLower
    , charIsUpper
    , charIsAlpha
    , charIsDigit
    , charIsOctDigit
    , charIsHexDigit
    , charIsAlphaNum
    , basicsToFloat
    , basicsIsNaN
    , basicsSqrt
    , basicsLogBase
    , basicsSin
    , basicsCos
    , basicsTan
    , basicsAsin
    , basicsAcos
    , basicsAtan
    , basicsAtan2
    , basicsRound
    , basicsFloor
    , basicsCeiling
    , basicsTruncate
    , basicsIsInfinite
    , basicsE
    , basicsPi
    , basicsRadians
    , basicsDegrees
    , basicsTurns
    , stringToFloat
    , stringIsEmpty
    , stringUncons
    , stringContains
    , stringSplit
    , stringLines
    , stringWords
    , stringIndexes
    , stringTrim
    , stringReplace
    , stringRepeat
    , stringLeft
    , stringRight
    , stringTrimLeft
    , stringTrimRight
    , stringToInt
    , stringAll
    , stringFilter
    , listSort
    , listSortBy
    , listMap3
    , parserChompBase10
    , parserConsumeBase
    , parserConsumeBase16
    , parserIsAsciiCode
    , parserIsSubChar
    , parserIsSubString
    , parserFindSubString
    )

-- The M3 prelude: a pure-core Elm module compiled BY the compiler itself at
-- startup (run.js injects this file's source as the first compilation unit,
-- so it participates in the multi-module pipeline exactly like a user
-- module).  Everything here must therefore live inside the compiler's own
-- supported subset: no `++`, no List/String stdlib modules, plain recursion
-- over case-expressions, literals, arithmetic and comparisons only.
--
-- Representation notes:
--   * Maybe/Result/Order are ordinary ADTs (vector[tag, a1..an] ctors generated
--     by the ctor mechanism, registered under BOTH their bare and
--     "Prelude."-qualified names).
--   * Lists are VM cons chains; `x :: xs` sugar lowers through UnConsPattern /
--     the cons emitter.
--   * map/filter/reverse are TAIL-recursive accumulator walkers so the
--     1000-element gate stays inside the VM's constant-depth tail-loop model;
--     foldl recurses in tail position directly.  append/sum/concat/foldr are
--     structurally non-tail convenience folds (documented in plan §8 M3 scope;
--     the gate exercises map/filter/foldl over 1000 elems).
--
-- String ops ride the VM byte-string prims (plan §3) THROUGH the curried
-- wrapper globals Lower.Module emits for them: `String.append` -> `cn`
-- (full source-order 2-arg concat), `String.length` -> `c-strlen` (BYTE
-- length), `String.sliceLen` -> `substring` (start LEN str — NOT real Elm's
-- (start, end) String.slice), and `fromInt` =
-- `cn ""` (cn renders numbers in decimal).  Those DOTTED names resolve via
-- the compiler's alias table to `.curried` wrapper globals, which are
-- emitted alongside every module (deduped identically on bundle merge).


type Order
    = LT
    | EQ
    | GT


type Maybe a
    = Just a
    | Nothing


type Result e a
    = Ok a
    | Err e


not b =
    if b then
        False

    else
        True


identity x =
    x


always x y =
    x


min a b =
    if a < b then
        a

    else
        b


max a b =
    if a > b then
        a

    else
        b


clamp lo hi x =
    if x < lo then
        lo

    else if x > hi then
        hi

    else
        x


-- STRUCTURAL COMPARE (elm/core Basics.compare parity) — replaces the old
-- Int-only version.  A pure-Elm dispatcher over the compare prim aliases
-- (see Lower.Module.comparePrimAliases): the VM < > prims are NUMERIC-ONLY,
-- so strings/lists/tuples compare structurally here.
--
--   * number? covers Int AND Float (VM promotes across the two, NaN -> EQ —
--     same as real Elm's JS Utils.cmp).
--   * Strings compare byte-lexicographically via the char-code prim (UTF-8
--     byte order; differs from JS UTF-16 code-unit order only for astral
--     chars).  Char rides this branch (chars lower to 1-byte strings).
--   * Lists AND tuples are cons chains: tuples are cons(a, cons(b, ...))
--     with the LAST element as terminal cdr (Expr.tupleCode), so the walker
--     recurses through `compare` itself — a proper list's tail re-dispatches
--     to cmpList/the nil rule, a tuple's terminal cdr compares by its own
--     structural order.  The nil-vs-cons prefix rule gives [] < (y :: ys).
--   * Ill-typed mixed comparisons (e.g. 5 vs "a") fall to EQ — the untyped
--     subset has no type error to raise.
--
-- `compare` is a RUNTIME-TYPE-TAG dispatcher (isNumber/isString/isCons/isNil),
-- which HM cannot type — it is the authentic elm/core Basics.compare surface,
-- which real Elm implements in the KERNEL.  Its body is therefore TRUSTED
-- (Type.Builtins.trustedBodies), and this signature (`comparable -> comparable
-- -> Order`, verbatim elm/core) is what the checker uses at every call site.


compare : comparable -> comparable -> Order
compare a b =
    if isNumber a then
        cmpNum a b

    else if isString a then
        cmpStrBytes 0 a b

    else if isCons a then
        cmpList a b

    else if isNil a then
        if isNil b then
            EQ

        else
            LT

    else
        EQ


cmpNum x y =
    if x < y then
        LT

    else if x > y then
        GT

    else
        EQ


cmpStrBytes i s t =
    let
        ca =
            charCode s i

        cb =
            charCode t i
    in
    if ca == -1 then
        if cb == -1 then
            EQ

        else
            LT

    else if cb == -1 then
        GT

    else if ca < cb then
        LT

    else if ca > cb then
        GT

    else
        cmpStrBytes (i + 1) s t


cmpList xs ys =
    if isNil xs then
        if isNil ys then
            EQ

        else
            LT

    else if isNil ys then
        GT

    else
        case xs of
            x :: xr ->
                case ys of
                    y :: yr ->
                        case compare x y of
                            EQ ->
                                compare xr yr

                            o ->
                                o

                    [] ->
                        GT

            [] ->
                LT


lt a b =
    case compare a b of
        LT ->
            True

        _ ->
            False


gt a b =
    case compare a b of
        GT ->
            True

        _ ->
            False


le a b =
    case compare a b of
        GT ->
            False

        _ ->
            True


ge a b =
    case compare a b of
        LT ->
            False

        _ ->
            True


eq a b =
    a == b


neq a b =
    not (a == b)



-- ====================== Maybe ======================


maybeMap f mx =
    case mx of
        Just x ->
            Just (f x)

        Nothing ->
            Nothing


maybeWithDefault d mx =
    case mx of
        Just x ->
            x

        Nothing ->
            d



-- ====================== Result =====================


resultMap f rx =
    case rx of
        Ok x ->
            Ok (f x)

        Err e ->
            Err e


resultWithDefault d rx =
    case rx of
        Ok x ->
            x

        Err _ ->
            d



-- ======================= List ======================
-- Shared tail-recursive walkers: reversed-accumulator folds finished by one
-- reverse, keeping order.


listRevGo acc xs =
    case xs of
        y :: rest ->
            listRevGo (y :: acc) rest

        [] ->
            acc


reverse xs =
    listRevGo [] xs


listMapGo f acc xs =
    case xs of
        y :: rest ->
            listMapGo f (f y :: acc) rest

        [] ->
            acc


map f xs =
    reverse (listMapGo f [] xs)


listFilterGo f acc xs =
    case xs of
        y :: rest ->
            if f y then
                listFilterGo f (y :: acc) rest

            else
                listFilterGo f acc rest

        [] ->
            acc


filter f xs =
    reverse (listFilterGo f [] xs)


foldl f z xs =
    case xs of
        y :: rest ->
            foldl f (f y z) rest

        [] ->
            z


-- Structurally non-tail (small-list convenience only; see header note).
foldr f z xs =
    case xs of
        y :: rest ->
            f y (foldr f z rest)

        [] ->
            z


isEmpty xs =
    case xs of
        [] ->
            True

        _ ->
            False


head xs =
    case xs of
        y :: _ ->
            y

        [] ->
            "head of empty list"


-- The REAL Elm `List.head : List a -> Maybe a` (the bare `head` above is a
-- legacy element-returning convenience with a String fallback; the dotted
-- `List.head` spelling used by the compiler's own source needs the Maybe
-- shape).
maybeHead : List a -> Maybe a
maybeHead xs =
    case xs of
        y :: _ ->
            Just y

        [] ->
            Nothing


tail xs =
    case xs of
        _ :: rest ->
            rest

        [] ->
            []


singleton x =
    x :: []


append xs ys =
    case xs of
        y :: rest ->
            y :: append rest ys

        [] ->
            ys


sum xs =
    case xs of
        y :: rest ->
            y + sum rest

        [] ->
            0


-- List.concat: flatten one level (non-tail; gate sizes are modest).
concat xss =
    case xss of
        xs :: rest ->
            append xs (concat rest)

        [] ->
            []


-- String.join.  The body rides the LINEAR `joinPrim` (Rt.join): one length
-- walk, ONE buffer, one copy per piece — O(total) bytes.  It used to be a
-- right fold of String.append, which copies BOTH operands at every step
-- (N parts of total length L copy ~L*N/2 bytes) and was the quadratic cost
-- in the compiler's own emit (perf-plan2 §3: byteCopyGo 52.9% at self-emit
-- scale).  Same class of fix as Str.repeat's doubling rebuild.  The alias
-- `joinPrim` is typed String -> List String -> String, so the body checks
-- honestly; the runtime reads len32/payload directly, which is sound because
-- the elements are checked Strings at every call site.
join sep strs =
    joinPrim sep strs


-- String.concat.  elm/core defines it as `String.join ""`, and the alias row
-- (`Lower/Resolve.elm`'s `String.concat`) points HERE; it used to point at the
-- LIST `concat` above, which refused every String program that used it
-- (`cannot unify List a with String`, MEASURED at Expand.elm:978).
stringConcat strs =
    join "" strs



-- ====================== String =====================


-- `fromInt` rides the `cn` prim (String.append), which RENDERS a number in
-- decimal when concatenated — a trusted lie the checker cannot see (String.append
-- is typed String -> String -> String), so the body is TRUSTED.
fromInt : Int -> String
fromInt n =
    String.append "" n



-- Tail-recursive LIST length (Elm's List.length).
length xs =
    lengthGo 0 xs


lengthGo acc xs =
    case xs of
        y :: rest ->
            lengthGo (acc + 1) rest

        [] ->
            acc


-- Tail-recursive drop (Elm's List.drop): negative n drops nothing.
drop n xs =
    if n <= 0 then
        xs

    else
        case xs of
            _ :: rest ->
                drop (n - 1) rest

            [] ->
                []



-- Tail-recursive take (Elm's List.take), the exact mirror of drop:
-- negative n takes nothing, n past the end takes everything.
take n xs =
    if n <= 0 then
        []

    else
        case xs of
            y :: rest ->
                y :: take (n - 1) rest

            [] ->
                []



-- ==================== Record field removal ====================
-- The runtime for `Record.remove '<label>' r` (the typechecker rewrites that
-- surface to `Prelude.removeFieldImpl "<label>" r`).  A record VALUE is an
-- assoc list of @p(symbol, value) pairs, so this walks it and drops the FIRST
-- matching pair only — returning `rest` on a match, NOT a full filter — which
-- is exactly the paper's `restrict` (outermost-occurrence removal) that scoped
-- labels require: with duplicate labels {x=1, x=2}, removing x leaves {x=2}
-- and `.x` then selects 2.  `intern` (processPrimAliases) makes the symbol from
-- the string; `==` lowers to the structural `=` prim.  The body is TRUSTED
-- (Type.Builtins.trustedBodies): it pattern-matches a record as a raw assoc
-- list, which the TRecord-typed checker must never see.

removeFieldImpl name rec =
    -- (E) a positional (tag-14) record is converted to an assoc chain first —
    -- this trusted body's walk is over the chain representation; a chain
    -- argument (host-built) passes through recToChain unchanged.
    case recToChain rec of
        ( k, v ) :: rest ->
            if k == intern name then
                rest

            else
                ( k, v ) :: removeFieldImpl name rest

        [] ->
            []



-- ==================== Label terms (A7b) ====================
-- `labelName`/`getField` are the two functions a `Label l` value has (their
-- call-site schemes are Type.Builtins': a `KLabel` quantifier, which HM cannot
-- express in a source annotation). Both bodies are TRUSTED, like
-- `removeFieldImpl` above, because they pattern-match a record as a raw assoc
-- chain. A label VALUE is its string at run time, so `labelName` is the
-- identity and `getField` interns the label once per step to match the
-- record's SYMBOL keys — the same assoc read a static `r.f` emits.

labelName lbl =
    lbl


getField lbl rec =
    case recToChain rec of
        ( k, v ) :: rest ->
            if k == intern lbl then
                v

            else
                getField lbl rest

        -- UNREACHABLE while `getFieldScheme` (`Type/Builtins.elm`) requires
        -- the record's row to have the label's index at its HEAD: a record
        -- without the field cannot be passed here, which every route the A7b
        -- review tried confirmed (MEASURED). Returning a value of the wrong
        -- type would be SILENT corruption if that precondition is ever
        -- relaxed (a `setField`, or a looser head rule), so the arm is LOUD
        -- instead: integer division by zero traps on both lanes (SIGFPE in
        -- the native binary, a raised error in the VM) rather than handing a
        -- caller an empty list where a `t` is expected.
        [] ->
            1 // 0



-- ==================== The typed route's lifts (L1c) ====================
-- The one-way door out of `Code τ`, and the SOUND value→text lift. Both bodies
-- are TRUSTED (`Type/Builtins.elm`), like the label terms above: their
-- call-site schemes carry the `Code` index, which HM cannot express as a source
-- annotation.
--
-- `render` is the IDENTITY because a typed quote's runtime value already IS the
-- text `Staging.quote` builds — H2's `TypedQuote` lowers to its `desugared` raw
-- application, so nothing new happens at run time. It is the ONE-WAY door: the
-- language has no `String -> Code τ` (that would be a trusted lie with no
-- precondition at all), and `Code τ` never unifies with String, so a residual
-- cannot be forged and then re-indexed.
--
-- `codeOfInt` is the SOUND lift: the text it answers IS a well-typed Int
-- literal (the same decimal spelling the parser reads back), so a template that
-- splices it is correct by construction and no trust is spent on the token.
-- There is deliberately NO LABEL lift — an identifier token has no such
-- argument (the spelling is a run-time String no type mentions); see
-- docs/staging.md, "the Var position".

render code =
    code


codeOfInt n =
    fromInt n



-- ====================== List helpers (M14 selfhost shims) ======================
-- The richer List surface the compiler's OWN source (Type/Lower/Zinc) needs:
-- plain recursive walkers over the existing Prelude combinators, so they stay
-- inside the supported subset (no List/String stdlib modules).


member : comparable -> List comparable -> Bool
member x xs =
    case xs of
        y :: rest ->
            if x == y then
                True

            else
                member x rest

        [] ->
            False


any : (a -> Bool) -> List a -> Bool
any f xs =
    case xs of
        y :: rest ->
            if f y then
                True

            else
                any f rest

        [] ->
            False


all : (a -> Bool) -> List a -> Bool
all f xs =
    case xs of
        y :: rest ->
            if f y then
                all f rest

            else
                False

        [] ->
            True


-- Tail-recursive accumulator walker (see `map`/`filter`): the earlier
-- `v :: filterMap f rest` put the recursive call in ARGUMENT position, so the
-- native (QBE) backend paid one C frame per element — the same shape as the
-- `fuse` recursion fixed in Zinc.Emit.  The trailing `reverse` is safe on both
-- build paths (Prelude.listRevGo is tail-recursive).
listFilterMapGo f acc xs =
    case xs of
        y :: rest ->
            case f y of
                Just v ->
                    listFilterMapGo f (v :: acc) rest

                Nothing ->
                    listFilterMapGo f acc rest

        [] ->
            acc


filterMap : (a -> Maybe b) -> List a -> List b
filterMap f xs =
    reverse (listFilterMapGo f [] xs)


concatMap : (a -> List b) -> List a -> List b
concatMap f xs =
    case xs of
        y :: rest ->
            append (f y) (concatMap f rest)

        [] ->
            []


map2 : (a -> b -> c) -> List a -> List b -> List c
map2 f xs ys =
    case xs of
        x :: xr ->
            case ys of
                y :: yr ->
                    f x y :: map2 f xr yr

                [] ->
                    []

        [] ->
            []


indexedMap : (Int -> a -> b) -> List a -> List b
indexedMap f xs =
    indexedMapGo f 0 xs


indexedMapGo : (Int -> a -> b) -> Int -> List a -> List b
indexedMapGo f i xs =
    case xs of
        y :: rest ->
            f i y :: indexedMapGo f (i + 1) rest

        [] ->
            []


partition : (a -> Bool) -> List a -> ( List a, List a )
partition f xs =
    partitionGo f xs [] []


partitionGo : (a -> Bool) -> List a -> List a -> List a -> ( List a, List a )
partitionGo f xs ys ns =
    case xs of
        y :: rest ->
            if f y then
                partitionGo f rest (y :: ys) ns

            else
                partitionGo f rest ys (y :: ns)

        [] ->
            ( reverse ys, reverse ns )


range : Int -> Int -> List Int
range lo hi =
    if lo > hi then
        []

    else
        lo :: range (lo + 1) hi


repeat : Int -> a -> List a
repeat n x =
    if n <= 0 then
        []

    else
        x :: repeat (n - 1) x


-- Integer modulo (both args non-negative at every selfhost call site: modBy 26
-- i, modBy 2 code).  `//` is the VM's integer division.
modBy : Int -> Int -> Int
modBy n x =
    x - (x // n) * n



-- ====================== Char / String helpers =====================
-- DUAL STRING (owner decision, ledger #1423/#1424).  TWO namespaces live in
-- this file:
--
--   * String.*  — elm/core's surface, CODE-POINT correct: a Char is one
--     Unicode scalar (a 1..4 byte UTF-8 string), Char.toCode decodes it,
--     Char.fromCode encodes it, String.fromChar is identity (the Char already
--     IS its UTF-8 sequence), and every index/length the surface returns is a
--     code-point index.  This is the drop-in-for-elm layer.
--
--   * ByteString.* — our byte layer: length is the stored byte count, every
--     index is a byte offset, and toList yields one Char per BYTE.  The
--     compiler's own sources use THIS one (owner's rule, chat #673), so no
--     compiler-internal text handling pays a UTF-8 walk.
--
-- The byte bodies are the ones this file always had (`stringToList`,
-- `stringSplit`, `stringIndexOf`, ... ); they now call the byte prims directly
-- (`byteLengthPrim`/`byteSlicePrim`) instead of `String.length`/`String.sliceLen`
-- so the two namespaces cannot silently swap models.  The code-point bodies
-- (`stringCp*`) are new and sit at the end of the string section.



-- TRUSTED: `c` (a Char) IS its UTF-8 sequence at runtime, so String.fromChar
-- needs no work.  Char.fromCode below is what guarantees the invariant.
stringFromChar : Char -> String
stringFromChar c =
    c


-- TRUSTED: the CODE POINT of a Char, decoded from its UTF-8 sequence.  A lone
-- continuation byte (a Char from ByteString.toList, say) has no sequence and
-- falls back to the byte itself, which keeps byte-level code total.
charToCode : Char -> Int
charToCode c =
    let
        b0 =
            charCode c 0
    in
    if b0 < 128 then
        b0

    else if b0 < 192 then
        b0

    else if b0 < 224 then
        let
            b1 =
                charCode c 1
        in
        if b1 < 0 then
            b0

        else
            ((b0 - 192) * 64) + (b1 - 128)

    else if b0 < 240 then
        let
            b1 =
                charCode c 1

            b2 =
                charCode c 2
        in
        if b1 < 0 || b2 < 0 then
            b0

        else
            ((b0 - 224) * 4096) + ((b1 - 128) * 64) + (b2 - 128)

    else
        let
            b1 =
                charCode c 1

            b2 =
                charCode c 2

            b3 =
                charCode c 3
        in
        if b1 < 0 || b2 < 0 || b3 < 0 then
            b0

        else
            ((b0 - 240) * 262144) + ((b1 - 128) * 4096) + ((b2 - 128) * 64) + (b3 - 128)


-- TRUSTED: shen.bytes->string of the byte list.  A Char is its UTF-8 sequence,
-- so the CODE-POINT encoder is the only one a Char value may hold; the byte
-- model's one-byte Char is `byteCharFromCode` below, used only by the
-- ByteString bodies.  n <= 0 is the NUL byte (real Elm's Char.fromCode has no
-- negative code point).
charFromCode : Int -> Char
charFromCode n =
    if n <= 0 then
        bytesToString (0 :: [])

    else if n <= 127 then
        bytesToString (n :: [])

    else if n <= 2047 then
        bytesToString
            ((192 + n // 64) :: (128 + modBy 64 n) :: [])

    else if n <= 65535 then
        bytesToString
            ((224 + n // 4096)
                :: (128 + modBy 64 (n // 64))
                :: (128 + modBy 64 n)
                :: []
            )

    else
        bytesToString
            ((240 + n // 262144)
                :: (128 + modBy 64 (n // 4096))
                :: (128 + modBy 64 (n // 64))
                :: (128 + modBy 64 n)
                :: []
            )


-- The BYTE model's one-byte Char: 0..255 is one byte, anything else keeps the
-- code-point encoding (so byte code that only ever passes a byte is exact).
byteCharFromCode : Int -> Char
byteCharFromCode n =
    if 0 <= n && n <= 255 then
        bytesToString (n :: [])

    else
        charFromCode n


-- One Char per BYTE: the ByteString model.  (String.toList is the code-point
-- walk, `stringCpToList` below.)
stringToList : String -> List Char
stringToList s =
    stringToListGo s 0 (byteLengthPrim s)


stringToListGo : String -> Int -> Int -> List Char
stringToListGo s i len =
    if i >= len then
        []

    else
        byteCharFromCode (charCode s i) :: stringToListGo s (i + 1) len


-- Real Elm's (start, end) slice over the byte-level substring prim.
stringSlice : Int -> Int -> String -> String
stringSlice start end s =
    byteSlicePrim start (end - start) s


stringDropLeft : Int -> String -> String
stringDropLeft n s =
    if n <= 0 then
        s

    else if n >= byteLengthPrim s then
        ""

    else
        byteSlicePrim n (byteLengthPrim s - n) s


stringDropRight : Int -> String -> String
stringDropRight n s =
    if n <= 0 then
        s

    else if n >= byteLengthPrim s then
        ""

    else
        byteSlicePrim 0 (byteLengthPrim s - n) s


stringStartsWith : String -> String -> Bool
stringStartsWith prefix s =
    byteSlicePrim 0 (byteLengthPrim prefix) s == prefix


stringEndsWith : String -> String -> Bool
stringEndsWith suffix s =
    let
        n =
            byteLengthPrim s - byteLengthPrim suffix
    in
    if n < 0 then
        False

    else
        byteSlicePrim n (byteLengthPrim suffix) s == suffix


-- TRUSTED: the 1-arg `str` prim renders any scalar (a Float here) to its
-- decimal text.
-- JS Number::toString parity (the selfhost csexp F atom must render EXACTLY
-- like real Elm's String.fromFloat, which is JS).  The VM `str` prim gives
-- the correct SHORTEST-ROUNDTRIP DIGITS but always in fixed notation with a
-- mandatory ".0" on integrals; this re-renders those digits in JS's form:
-- exponential iff k > 21 or k <= -6 (k = decimal weight of the first
-- significant digit), "d.ddd" / "0.00ddd" / plain digits otherwise.  NaN and
-- the infinities pass through unchanged (same spellings in both).
stringFromFloat : Float -> String
stringFromFloat f =
    jsFloatText (strPrim f)


-- JS Number::toString parity over the `str` prim's text (see the note above
-- stringFromFloat).  Non-decimal texts (NaN / Infinity) pass through as-is:
-- both runtimes spell them identically.
jsFloatText : String -> String
jsFloatText text =
    let
        len =
            byteLengthPrim text
    in
    if len == 0 then
        text

    else if charCode text 0 == 45 then
        -- "-" sign (a decimal negative, or -Infinity)
        if len > 1 && 48 <= charCode text 1 && charCode text 1 <= 57 then
            String.append "-" (jsFloatUnsigned text 1 len)

        else
            text

    else if 48 <= charCode text 0 && charCode text 0 <= 57 then
        jsFloatUnsigned text 0 len

    else
        -- NaN / Infinity
        text


jsFloatUnsigned : String -> Int -> Int -> String
jsFloatUnsigned text at end =
    let
        intEnd =
            digitsEnd text at end

        fracEnd =
            if charCode text intEnd == 46 then
                digitsEnd text (intEnd + 1) end

            else
                intEnd
    in
    jsFloatDigits text at intEnd fracEnd


digitsEnd : String -> Int -> Int -> Int
digitsEnd text i end =
    if i < end && 48 <= charCode text i && charCode text i <= 57 then
        digitsEnd text (i + 1) end

    else
        i


-- digits [at, fracEnd) with the '.' at intEnd skipped: LOGICAL digit index
-- space (0 = first int digit).  intCount = digits before the point; a digit
-- at logical i is at byte at+i while i < intCount, else at intEnd+1+(i-intCount).
jsFloatDigits : String -> Int -> Int -> Int -> String
jsFloatDigits text at intEnd fracEnd =
    let
        intCount =
            intEnd - at

        hasFrac =
            fracEnd > intEnd

        digitCount =
            intCount
                + (if hasFrac then
                    fracEnd - intEnd - 1

                   else
                    0
                  )

        digitAt i =
            if i < intCount then
                charCode text (at + i)

            else
                charCode text (intEnd + 1 + (i - intCount))

        firstSig =
            jsFirstSignificantDigit digitAt digitCount 0

        lastSig =
            jsLastSignificantDigit digitAt digitCount (digitCount - 1)
    in
    if firstSig == -1 then
        "0"

    else
        let
            k =
                intCount - firstSig

            n =
                lastSig - firstSig + 1

            sig =
                jsSigOfDigits digitAt firstSig lastSig 0
        in
        if k > 21 || k <= -6 then
            jsExponential sig n k

        else
            jsFixed sig n k


-- first logical digit index whose value is not "0" (-1 when all zeros)
jsFirstSignificantDigit : (Int -> Int) -> Int -> Int -> Int
jsFirstSignificantDigit digitAt count i =
    if i >= count then
        -1

    else if digitAt i == 48 then
        jsFirstSignificantDigit digitAt count (i + 1)

    else
        i


-- last logical digit index whose value is not "0" (trailing zeros stripped)
jsLastSignificantDigit : (Int -> Int) -> Int -> Int -> Int
jsLastSignificantDigit digitAt count i =
    if i < 0 then
        -1

    else if digitAt i == 48 then
        jsLastSignificantDigit digitAt count (i - 1)

    else
        i


-- significand of digits [from, to] inclusive (both logical indices)
jsSigOfDigits : (Int -> Int) -> Int -> Int -> Int -> Int
jsSigOfDigits digitAt from to acc =
    if from > to then
        acc

    else
        jsSigOfDigits digitAt (from + 1) to (acc * 10 + (digitAt from - 48))


-- digits (as Int significand), n = digit count, k = weight of d1: JS fixed
-- notation.  intPart = d1..dk, frac = dk+1..dn (or zeros when k >= n).
jsFixed : Int -> Int -> Int -> String
jsFixed sig n k =
    if k <= 0 then
        String.append "0."
            (String.append (zeroRun (0 - k)) (intDigits sig n 0))

    else if k < n then
        String.append (intDigits (sig // pow10 (n - k)) k 0)
            (String.append "." (intDigits (modBy (pow10 (n - k)) sig) (n - k) 0))

    else
        String.append (intDigits sig n 0) (zeroRun (k - n))


-- exponential: d1 [. d2..dn] e (+|-) (k-1)
jsExponential : Int -> Int -> Int -> String
jsExponential sig n k =
    String.append (intDigits (sig // pow10 (n - 1)) 1 0)
        (String.append
            (if n > 1 then
                String.append "." (intDigits (modBy (pow10 (n - 1)) sig) (n - 1) 0)

             else
                ""
            )
            (String.append "e"
                (if k - 1 >= 0 then
                    String.append "+" (fromInt (k - 1))

                 else
                    fromInt (k - 1)
                )
            )
        )


zeroRun : Int -> String
zeroRun count =
    if count <= 0 then
        ""

    else
        String.append "0" (zeroRun (count - 1))


-- decimal digits of a non-negative Int, padded WITH leading zeros to width.
intDigits : Int -> Int -> Int -> String
intDigits value width depth =
    if value < 10 then
        if width - depth > 1 then
            String.append "0" (intDigits value width (depth + 1))

        else
            stringFromChar (charFromCode (48 + value))

    else
        String.append (intDigits (value // 10) width (depth + 1))
            (stringFromChar (charFromCode (48 + modBy 10 value)))


pow10 : Int -> Int
pow10 n =
    if n <= 0 then
        1

    else
        10 * pow10 (n - 1)


-- String.fromList over the byte-level Char model (each Char is one byte).
stringFromList : List Char -> String
stringFromList chars =
    case chars of
        c :: rest ->
            String.append (stringFromChar c) (stringFromList rest)

        [] ->
            ""


-- ASCII byte case-mapping; non-ASCII bytes pass through unchanged (the
-- Unicode classification the selfhost corpus needs lives in Char.Extra's own
-- `code <= ...` range tests, not in String.toLower/toUpper).
charToLower : Char -> Char
charToLower c =
    let
        n =
            charToCode c
    in
    if 65 <= n && n <= 90 then
        charFromCode (n + 32)

    else
        c


charToUpper : Char -> Char
charToUpper c =
    let
        n =
            charToCode c
    in
    if 97 <= n && n <= 122 then
        charFromCode (n - 32)

    else
        c


stringToLower : String -> String
stringToLower s =
    stringFromList (map charToLower (stringToList s))


stringToUpper : String -> String
stringToUpper s =
    stringFromList (map charToUpper (stringToList s))


stringAny : (Char -> Bool) -> String -> Bool
stringAny f s =
    any f (stringToList s)


stringCons : Char -> String -> String
stringCons c s =
    String.append (stringFromChar c) s


stringFoldr : (Char -> b -> b) -> b -> String -> b
stringFoldr f z s =
    foldr f z (stringToList s)


-- Decimal -> Float over the grammar
--   ['-'|'+'] digits [ '.' digits ] [ ('e'|'E') ['+'|'-'] digits ]
-- and NOTHING else (no surrounding space, no "1.", no "0x1A", no
-- "Infinity"): the validator below is the whole of that rule.
--
-- THE CONVERSION IS libc's strtod, through the `strToFloat` prim, and it has
-- to be: a correctly rounded decimal->binary conversion needs more working
-- precision than one f64 carries.  The hand-rolled version this replaces
-- divided an Int significand by a power of ten, which is correctly rounded
-- only while the significand fits 2^53 AND the power fits 2^22 — past that the
-- Int shift WRAPPED and the answer was garbage (MEASURED: "6.022e23" ->
-- 6039713751687496000, "1e22" -> 1864712049423024000, "5e-324" -> 0, and
-- pow10Float itself returned i64-wrapped ints for every n >= 19).  strtod is
-- the tree's own float oracle — Rt.fShortest round-trips the PRINTED form
-- through the same call — so a printed float parses back to its own bits.
-- strtod accepts more than this function may (leading whitespace, hex, a
-- trailing "abc"), which is why the string is VALIDATED here first and the
-- prim never sees a shape the grammar rejects.
--
-- The walkers are TOP-LEVEL: let-bound functions cannot see their own name, so
-- self-recursion must live at module scope.
stringToFloat : String -> Maybe Float
stringToFloat s =
    if floatGrammarOk s then
        Just (strToFloatPrim s)

    else
        Nothing


-- The grammar, as a yes/no over byte offsets: one optional sign, a digit run,
-- an optional '.' digit run, then either the end or an exponent whose digit
-- run reaches the end (no trailing junk).
floatGrammarOk : String -> Bool
floatGrammarOk s =
    let
        len =
            byteLengthPrim s

        start =
            if len > 0 && (charCode s 0 == 45 || charCode s 0 == 43) then
                1

            else
                0
    in
    if start >= len || not (48 <= charCode s start && charCode s start <= 57) then
        False

    else
        case floatDigitsTo s len start of
            Nothing ->
                False

            Just at ->
                if at >= len then
                    True

                else if charCode s at == 101 || charCode s at == 69 then
                    floatExponentOk s len (floatExponentStart s len at)

                else
                    False


-- the offset just past the 'e' and its optional sign
floatExponentStart : String -> Int -> Int -> Int
floatExponentStart s len at =
    let
        first =
            at + 1
    in
    if first < len && (charCode s first == 43 || charCode s first == 45) then
        first + 1

    else
        first


-- the integer digit run from j, then at most ONE '.' with a digit run of its
-- own: the offset it stopped at, or Nothing when a '.' introduces no digit
-- (no "1." and no "1..2" — a second '.' is just a stop the caller rejects).
floatDigitsTo : String -> Int -> Int -> Maybe Int
floatDigitsTo s len j =
    if j >= len then
        Just j

    else if 48 <= charCode s j && charCode s j <= 57 then
        floatDigitsTo s len (j + 1)

    else if charCode s j == 46 then
        if 48 <= charCode s (j + 1) && charCode s (j + 1) <= 57 then
            floatFractionTo s len (j + 1)

        else
            Nothing

    else
        Just j


floatFractionTo : String -> Int -> Int -> Maybe Int
floatFractionTo s len j =
    if j < len && 48 <= charCode s j && charCode s j <= 57 then
        floatFractionTo s len (j + 1)

    else
        Just j


-- an exponent needs at least one digit and must consume the rest of the string
floatExponentOk : String -> Int -> Int -> Bool
floatExponentOk s len j =
    if j < len && 48 <= charCode s j && charCode s j <= 57 then
        floatExponentDigits s len (j + 1)

    else
        False


floatExponentDigits : String -> Int -> Int -> Bool
floatExponentDigits s len j =
    if j >= len then
        True

    else if 48 <= charCode s j && charCode s j <= 57 then
        floatExponentDigits s len (j + 1)

    else
        False


charIsLower : Char -> Bool
charIsLower c =
    let
        n =
            charToCode c
    in
    97 <= n && n <= 122


charIsUpper : Char -> Bool
charIsUpper c =
    let
        n =
            charToCode c
    in
    65 <= n && n <= 90


charIsAlpha : Char -> Bool
charIsAlpha c =
    charIsLower c || charIsUpper c


charIsDigit : Char -> Bool
charIsDigit c =
    let
        n =
            charToCode c
    in
    48 <= n && n <= 57


charIsOctDigit : Char -> Bool
charIsOctDigit c =
    let
        n =
            charToCode c
    in
    48 <= n && n <= 55


charIsHexDigit : Char -> Bool
charIsHexDigit c =
    charIsDigit c
        || (let
                n =
                    charToCode c
            in
            97 <= n && n <= 102 || 65 <= n && n <= 70
           )


charIsAlphaNum : Char -> Bool
charIsAlphaNum c =
    charIsAlpha c || charIsDigit c


-- TRUSTED: the VM number is untyped (Int/Float promote), so the identity is
-- the faithful Int->Float widening.
basicsToFloat : Int -> Float
basicsToFloat n =
    n


-- ================== elm/core's Basics MATH KERNEL ==================
--
-- THE GAP THIS CLOSES (MEASURED against the real package): real elm/core's
-- Basics.elm exposes sixteen Math-backed functions plus the two constants
-- `e`/`pi`, and every one of them is `Elm.Kernel.Basics.x` — a KERNEL call,
-- not Elm.  This tree had NONE of them (`basicsIsNaN` answered a constant
-- `False`; the other fifteen names did not exist), so a ported module's
-- `sqrt`/`round`/`isNaN` was an unknown-name error while the libraries that
-- motivate the port (elm/parser, elm/core's own Array) are written against
-- them.  `Char/Extra.elm` was the one in-tree CALLER: its surrogate probe is
-- `Basics.isNaN (Basics.toFloat (Char.toCode c))`, which the stub answered
-- correctly by accident and these bindings answer for the right reason.
--
-- THE BINDING IS THE `stringFromFloat` SHAPE ABOVE, not a new mechanism: a
-- one-line Elm body calling the runtime prim (`sqrtPrim f`).  Unlike
-- stringFromFloat's, these bodies TYPE-CHECK HONESTLY — the wrapper's scheme
-- is in Type.Builtins.primWrapperSchemes, so `sqrtPrim : Float -> Float` and
-- no `trustedBodies` entry is needed (a wrong body would be a type error
-- here, not a silent lie).  The runtime side is runtime.mid's sixteen-seat
-- block, and the arithmetic is libm's because Basics.js's is Math.* — the
-- same class of routine, so the value is the same double, not a cheaper
-- analogue.  `logBase`/`atan2` keep Elm's argument order (base first, y
-- first).
--
-- THE SEMANTICS ARE MIRRORED FROM Basics.elm, NOT IMPROVED: `round` is
-- Math.round (half toward +Infinity), `truncate` is `n | 0`, `degrees` is
-- `(angle * pi) / 180` and `turns` is `(2 * pi) * angle` in THAT order — the
-- grouping changes the last bit, so it is copied rather than reassociated.
-- The four Int-returning seats REFUSE NaN/Infinity by name (runtime.mid).
--
-- `e`/`pi` ARE LITERALS.  A double cannot be computed into the right bits,
-- so these are 2.718281828459045 and 3.141592653589793: the exact doubles
-- Math.E and Math.PI hold, written so the compiler's own float literal path
-- stores those bits (MEASURED: the fixture prints both back).
basicsSqrt : Float -> Float
basicsSqrt x =
    sqrtPrim x


basicsLogBase : Float -> Float -> Float
basicsLogBase base number =
    logBasePrim base number


basicsSin : Float -> Float
basicsSin x =
    sinPrim x


basicsCos : Float -> Float
basicsCos x =
    cosPrim x


basicsTan : Float -> Float
basicsTan x =
    tanPrim x


basicsAsin : Float -> Float
basicsAsin x =
    asinPrim x


basicsAcos : Float -> Float
basicsAcos x =
    acosPrim x


basicsAtan : Float -> Float
basicsAtan x =
    atanPrim x


basicsAtan2 : Float -> Float -> Float
basicsAtan2 y x =
    atan2Prim y x


basicsRound : Float -> Int
basicsRound x =
    roundPrim x


basicsFloor : Float -> Int
basicsFloor x =
    floorPrim x


basicsCeiling : Float -> Int
basicsCeiling x =
    ceilingPrim x


basicsTruncate : Float -> Int
basicsTruncate x =
    truncatePrim x


basicsIsNaN : Float -> Bool
basicsIsNaN x =
    isNaNPrim x


basicsIsInfinite : Float -> Bool
basicsIsInfinite x =
    isInfinitePrim x


basicsE : Float
basicsE =
    2.718281828459045


basicsPi : Float
basicsPi =
    3.141592653589793


basicsRadians : Float -> Float
basicsRadians angleInRadians =
    angleInRadians


basicsDegrees : Float -> Float
basicsDegrees angleInDegrees =
    (angleInDegrees * basicsPi) / 180


basicsTurns : Float -> Float
basicsTurns angleInTurns =
    (2 * basicsPi) * angleInTurns


-- ==================== elm/parser's Elm.Kernel.Parser ====================
--
-- WHY THIS IS ELM AND NOT MID-C, stated before the code because it is a
-- deliberate departure from "swap the elm-lang JS kernels to Mid-C".
--
-- MEASURED FIRST: this tree has NO Elm.Kernel precedent at all — zero
-- `Elm.Kernel` mentions in osier-compiler/src or osier-compiler/runtime.mid —
-- so there is no C-seat convention to follow.  `import Elm.Kernel.Parser` in a
-- package source is an import the compiler never validates, and
-- `Elm.Kernel.Parser.f` is a DOTTED token the alias table rewrites.  That IS the
-- minimal seat: one alias row per function (Lower.Resolve.preludeTable) pointing
-- at a Prelude body.
--
-- WHY NOT A Mid-C DEFUN IN runtime.mid, function by function:
--   * isSubChar takes an ELM CLOSURE.  A Mid defun applying a closure needs the
--     val/word-arm call machinery (rt_call0..32 + Rt.apply), and `Rt.apply`'s
--     own body is `>>> QBE_VAL-ONLY`: there is no arm-neutral closure call a
--     runtime defun can make.  This is the hard one.
--   * isSubString/findSubString/consumeBase/consumeBase16 return TUPLES, so a Mid
--     defun would have to allocate cons cells itself: `Rt.cons` has FOUR arm-split
--     definitions in runtime.mid (val/word x young/old) — the exact allocation
--     region another lane is rewriting right now.
--   * runtime.mid is the shared file the native-frames lane is live in.
-- The two scalar ones (chompBase10, isAsciiCode) WOULD be cheap Mid-C seats; they
-- are here so the kernel has ONE home and one set of semantics.  IF the parser
-- becomes hot, that split is its own unit with its own probe — not this one.
--
-- SEMANTICS.  The only kernel spec in the corpus is the doc text in
-- Parser/Advanced.elm (the package's Elm/Kernel/Parser.js is NOT in the fetched
-- sources), and the byte-string model forces these deviations, ALL documented on
-- the functions below:
--   1. A Char is ONE BYTE, exactly like `Prelude.charToCode` (first byte) and
--      `stringToList`/`charFromCode` already model it.  Offsets are byte offsets.
--      Real Elm's UTF-16 code units (1 or 2) become 1 byte; a multi-byte UTF-8
--      character is several Chars, as it already is for String.toList here.
--   2. Columns count BYTES, where real Elm counts UTF-16 code units.  They agree
--      on all ASCII input, which is what every elm/parser consumer feeds it.
--   3. `findSubString` on failure returns the row/col reached at the END of the
--      source, which is the shape Parse.Advanced's `chompUntilEndOr` documents:
--      `findSubString "42" 7 1 18 "Is 42 the answer?" == (-1, 1, 18)`.


-- elm/core String.isEmpty.  It needs its own function: the bare `isEmpty` in
-- scope is the LIST one, so `String.isEmpty` had no dotted row at all.
stringIsEmpty : String -> Bool
stringIsEmpty s =
    byteLengthPrim s == 0


-- elm/core String.uncons: the first Char (one byte, deviation 1) and the rest.
stringUncons : String -> Maybe ( Char, String )
stringUncons s =
    let
        n =
            byteLengthPrim s
    in
    if n == 0 then
        Nothing

    else
        Just ( byteCharFromCode (charCode s 0), stringSlice 1 n s )


-- ============ elm/core String + List.sort (S5 kernel shims) ===================
-- THE MISSING elm/core SURFACE for the sources outside the selfhost manifest
-- (TestMain's 799 call sites, Expand's 7, Main's 1 — MEASURED by a dotted-name
-- walk over src/, ranked in the S5 report).  These are the dotted
-- `String.*`/`List.*` spellings, so the rows that reach them live in
-- Lower/Resolve.elm's preludeTable beside the 21 existing String rows — NOT in
-- a core-libs/String.elm, which nothing would load: a qualified `String.x` is
-- resolved by (a) an alias-table row and (b) globals membership, and a
-- core-libs module would have to be in run.js's CORPUS *and*
-- selfhost/NativeMain.elm's coreLibs list to be in anyone's source set, while
-- the 21 existing rows would still SHADOW it (alias rows are tried before raw
-- globals: Mid/FromAst.elm:900-924).
--
-- EVERY BODY IS ELM'S, read from elm/core 1.0.5 (String.elm + its
-- Elm/Kernel/String.js) at the byte model this file already fixes at :862: one
-- Char per byte, offsets are BYTE offsets.  NOT from core-libs/Str.elm, which
-- is lipgloss-flavoured and differs from elm on exactly the three points that
-- matter (`split "" s` = [ s ], `lines` keeps a trailing "", `replace ""` is
-- identity — Str.elm:28-40 says so itself).
--
-- The byte model's one systematic deviation, unchanged by this block: a
-- character model where elm counts UTF-16 code units, we count bytes.  It is
-- invisible on ASCII input (every measured call site) and shows up as extra
-- entries/offsets on multi-byte input; tools/bench/elm-core-semantics pins the
-- ASCII answers against a real-elm oracle (see the String/list rows there).


-- JS `indexOf`, over BYTES: the first offset >= `from` where `needle` occurs,
-- or -1.  An empty needle matches at `from` (elm's `contains ""` is True).
stringIndexOf : String -> String -> Int -> Int
stringIndexOf needle hay from =
    let
        n =
            byteLengthPrim needle

        hlen =
            byteLengthPrim hay
    in
    if from < 0 || from > hlen - n then
        -1

    else if stringMatchAt needle hay from 0 n then
        from

    else
        stringIndexOf needle hay (from + 1)


stringMatchAt : String -> String -> Int -> Int -> Int -> Bool
stringMatchAt needle hay i j n =
    if j >= n then
        True

    else if charCode needle j == charCode hay (i + j) then
        stringMatchAt needle hay i (j + 1) n

    else
        False


-- `_String_contains`: `str.indexOf(sub) > -1`.
stringContains : String -> String -> Bool
stringContains sub s =
    stringIndexOf sub s 0 > -1


-- `_String_split` (JS String.prototype.split with a STRING separator): the
-- separator is non-overlapping, a separator at either end yields an empty
-- entry, `split "" ""` is [] and `split "" "ab"` is one entry per BYTE.
stringSplit : String -> String -> List String
stringSplit sep s =
    if byteLengthPrim sep == 0 then
        stringSplitBytes s 0 (byteLengthPrim s)

    else
        stringSplitGo sep s 0 (byteLengthPrim s)


stringSplitBytes : String -> Int -> Int -> List String
stringSplitBytes s i n =
    if i >= n then
        []

    else
        byteSlicePrim i 1 s :: stringSplitBytes s (i + 1) n


stringSplitGo : String -> String -> Int -> Int -> List String
stringSplitGo sep s from n =
    let
        at =
            stringIndexOf sep s from
    in
    if at < 0 then
        [ byteSlicePrim from (n - from) s ]

    else
        byteSlicePrim from (at - from) s
            :: stringSplitGo sep s (at + byteLengthPrim sep) n


-- `_String_lines`: `split /\r\n|\r|\n/` — "\r\n" is ONE separator, a trailing
-- newline leaves a trailing "" (elm's, unlike Str.lines' Go-parity answer for
-- the same input is the SAME here; the difference is only `split "\n"`), and
-- "" is [ "" ].
stringLines : String -> List String
stringLines s =
    stringLinesGo s 0 0 (byteLengthPrim s)


stringLinesGo : String -> Int -> Int -> Int -> List String
stringLinesGo s from i n =
    if i >= n then
        [ byteSlicePrim from (n - from) s ]

    else
        let
            b =
                charCode s i
        in
        if b == 10 || b == 13 then
            let
                next =
                    if b == 13 && charCode s (i + 1) == 10 then
                        i + 2

                    else
                        i + 1
            in
            byteSlicePrim from (i - from) s :: stringLinesGo s next next n

        else
            stringLinesGo s from (i + 1) n


-- The BYTE LENGTH of the whitespace character at `i`, or 0 when the byte there
-- starts no whitespace.  JS `\s` is what `_String_trim`/`_String_words` use:
-- the six ASCII ones, then the UTF-8 spellings of U+00A0, U+1680,
-- U+2000..U+200A, U+2028, U+2029, U+202F, U+205F, U+3000 and U+FEFF.  Trimming
-- whole sequences (not single bytes) is what makes `String.trim` agree with
-- elm on non-ASCII whitespace while every index it returns stays a BYTE index.
wsLenAt : String -> Int -> Int
wsLenAt s i =
    let
        b0 =
            charCode s i

        b1 =
            charCode s (i + 1)

        b2 =
            charCode s (i + 2)
    in
    if b0 == 32 || b0 == 9 || b0 == 10 || b0 == 11 || b0 == 12 || b0 == 13 then
        1

    else if b0 == 194 && b1 == 160 then
        2

    else if b0 == 225 && b1 == 154 && b2 == 128 then
        3

    else if b0 == 226 && b1 == 128 && (128 <= b2 && b2 <= 138) then
        3

    else if b0 == 226 && b1 == 128 && (b2 == 168 || b2 == 169 || b2 == 175) then
        3

    else if b0 == 226 && b1 == 129 && b2 == 159 then
        3

    else if b0 == 227 && b1 == 128 && b2 == 128 then
        3

    else if b0 == 239 && b1 == 187 && b2 == 191 then
        3

    else
        0


wsSkip : String -> Int -> Int -> Int
wsSkip s i n =
    if i >= n then
        i

    else
        let
            w =
                wsLenAt s i
        in
        if w > 0 then
            wsSkip s (i + w) n

        else
            i


-- `_String_trim` (JS String.prototype.trim, which is `\s` on both ends).
stringTrim : String -> String
stringTrim s =
    let
        n =
            byteLengthPrim s

        start =
            wsSkip s 0 n
    in
    stringSlice start (trimEndAt s start n) s


-- The END offset (exclusive) of the last non-whitespace character: walk once,
-- remembering the end of the last character that was not whitespace.
trimEndAt : String -> Int -> Int -> Int
trimEndAt s i n =
    trimEndAtGo s i n i


trimEndAtGo : String -> Int -> Int -> Int -> Int
trimEndAtGo s i n last =
    if i >= n then
        last

    else
        let
            w =
                wsLenAt s i
        in
        if w > 0 then
            trimEndAtGo s (i + w) n last

        else
            trimEndAtGo s (i + 1) n (i + 1)


-- `_String_words`: `str.trim().split(/\s+/)`.  NOTE the empty case: JS's
-- "".split(regex) is [ "" ], so `String.words ""` is [ "" ] and not [] — that
-- is elm's answer, not a slip here.
stringWords : String -> List String
stringWords s =
    let
        t =
            stringTrim s
    in
    if byteLengthPrim t == 0 then
        [ "" ]

    else
        stringWordsGo t 0 0 (byteLengthPrim t)


stringWordsGo : String -> Int -> Int -> Int -> List String
stringWordsGo t from i n =
    if i >= n then
        [ byteSlicePrim from (n - from) t ]

    else
        let
            w =
                wsLenAt t i
        in
        if w > 0 then
            let
                next =
                    wsSkip t i n
            in
            byteSlicePrim from (i - from) t :: stringWordsGo t next next n

        else
            stringWordsGo t from (i + 1) n


-- `_String_indexes`: non-overlapping BYTE offsets of `sub`; [] for an empty or
-- absent needle (elm short-circuits on `subLen < 1`, so it is NOT a match at
-- every offset).
stringIndexes : String -> String -> List Int
stringIndexes sub s =
    if byteLengthPrim sub == 0 then
        []

    else
        stringIndexesGo sub s 0


stringIndexesGo : String -> String -> Int -> List Int
stringIndexesGo sub s from =
    let
        at =
            stringIndexOf sub s from
    in
    if at < 0 then
        []

    else
        at :: stringIndexesGo sub s (at + byteLengthPrim sub)


-- `_String_trim*`: trimLeft/trimRight are the same walk bounded to one end.
stringTrimLeft : String -> String
stringTrimLeft s =
    stringDropLeft (wsSkip s 0 (byteLengthPrim s)) s


stringTrimRight : String -> String
stringTrimRight s =
    let
        n =
            byteLengthPrim s
    in
    stringSlice 0 (trimEndAt s 0 n) s


-- `repeat n chunk` (String.repeat): n <= 0 repeats nothing.  Rides the native
-- `repeat` prim (ONE allocRaw, filled by doubling) through the typed
-- `repeatPrim` alias — the same body core-libs/Str.elm:128 uses; the prim's
-- own bound (cnt <= 0 or an empty chunk) is elm's answer too.
stringRepeat : Int -> String -> String
stringRepeat n chunk =
    repeatPrim n chunk


-- `String.left n` = `if n < 1 then "" else slice 0 n string`, with the end
-- clamped at the length (the `substring` prim clamps anyway; the guard keeps
-- the intent readable and avoids a copy when n >= length).
stringLeft : Int -> String -> String
stringLeft n s =
    let
        len =
            byteLengthPrim s
    in
    if n < 1 then
        ""

    else if n >= len then
        s

    else
        byteSlicePrim 0 n s


-- `String.right n` = `if n < 1 then "" else slice -n length string`.
stringRight : Int -> String -> String
stringRight n s =
    let
        len =
            byteLengthPrim s
    in
    if n < 1 then
        ""

    else if n >= len then
        s

    else
        byteSlicePrim (len - n) n s


-- `replace before after string = join after (split before string)` — elm/core's
-- own definition, so the empty-needle case falls out of `split` (one entry per
-- byte, then `after` between them) exactly as elm does it.
stringReplace : String -> String -> String -> String
stringReplace before after s =
    join after (stringSplit before s)


-- `_String_toInt`: an optional '+'/'-', then DIGITS and nothing else (no
-- surrounding space, no "1.0", no "0x1A"); a lone sign and "" are Nothing.  The
-- accumulator is an Int: elm accumulates in a JS double, so a value past 2^53
-- would differ — no call site reaches that (line/column numbers).
stringToInt : String -> Maybe Int
stringToInt s =
    let
        n =
            byteLengthPrim s

        first =
            charCode s 0

        start =
            if first == 43 || first == 45 then
                1

            else
                0
    in
    if start >= n || not (stringAllDigits s start n) then
        Nothing

    else
        let
            value =
                stringDigitsValue s start n 0
        in
        if first == 45 then
            Just (0 - value)

        else
            Just value


stringAllDigits : String -> Int -> Int -> Bool
stringAllDigits s i n =
    if i >= n then
        True

    else
        let
            b =
                charCode s i
        in
        if 48 <= b && b <= 57 then
            stringAllDigits s (i + 1) n

        else
            False


stringDigitsValue : String -> Int -> Int -> Int -> Int
stringDigitsValue s i n acc =
    if i >= n then
        acc

    else
        stringDigitsValue s (i + 1) n (acc * 10 + (charCode s i - 48))


-- String.all / String.filter: one Char per byte, exactly like `stringAny` and
-- `stringFoldr` above (the BYTE model; these are ByteString's bodies — the
-- String.* rows for all/filter/any/foldr point at the stringCp* twins below).
stringAll : (Char -> Bool) -> String -> Bool
stringAll f s =
    all f (stringToList s)


stringFilter : (Char -> Bool) -> String -> String
stringFilter f s =
    stringFromList (filter f (stringToList s))


-- ===================== the CODE-POINT String bodies =========================
-- The String.* rows in Lower.Resolve.elm name THESE.  Each is elm/core's own
-- definition with code-point indices: `cpLengthPrim` counts code points,
-- `cpSlicePrim` copies n code points from i, and a Char is one code point
-- (Char.fromCode encodes it, Char.toCode decodes it — see the top of this
-- section).  The BYTE bodies above are unchanged and are ByteString's.
stringCpLength : String -> Int
stringCpLength s =
    cpLengthPrim s


stringCpToList : String -> List Char
stringCpToList s =
    stringCpToListGo s 0 (byteLengthPrim s)


stringCpToListGo : String -> Int -> Int -> List Char
stringCpToListGo s i n =
    if i >= n then
        []

    else
        let
            w =
                utf8WidthAt s i n
        in
        byteSlicePrim i w s :: stringCpToListGo s (i + w) n


-- The UTF-8 sequence width from the lead byte, clamped to the bytes that
-- remain.  Invalid leads (continuation bytes, 0xC0/0xC1, > 0xF4) are ONE byte.
-- THIS IS THE ONE RULE BOTH SIDES USE (w680): runtime.mid's Rt.cp-length and
-- Rt.cp-index walk with this same width function, so a lone continuation byte
-- is one 1-byte code point on both sides and String.length agrees with
-- List.length (String.toList) on malformed input.  A Char from String.toList is
-- therefore always a whole sequence for valid UTF-8 and a single byte (or the
-- bytes that remain of a truncated sequence) for malformed input.
utf8WidthAt : String -> Int -> Int -> Int
utf8WidthAt s i n =
    let
        b =
            charCode s i

        room =
            n - i
    in
    if b < 194 then
        1

    else if b < 224 then
        min 2 room

    else if b < 240 then
        min 3 room

    else if b < 245 then
        min 4 room

    else
        1


-- elm's slice index rule: negative counts from the end, then clamp to [0, len].
clampIndex : Int -> Int -> Int
clampIndex idx len =
    if idx < 0 then
        max 0 (len + idx)

    else
        min idx len


stringCpSlice : Int -> Int -> String -> String
stringCpSlice start end s =
    let
        len =
            cpLengthPrim s

        lo =
            clampIndex start len

        hi =
            clampIndex end len
    in
    if hi <= lo then
        ""

    else
        cpSlicePrim lo (hi - lo) s


-- ByteString.slice: elm's (start, end) slice over BYTE offsets.
stringByteSlice : Int -> Int -> String -> String
stringByteSlice start end s =
    let
        len =
            byteLengthPrim s

        lo =
            clampIndex start len

        hi =
            clampIndex end len
    in
    if hi <= lo then
        ""

    else
        byteSlicePrim lo (hi - lo) s


stringCpDropLeft : Int -> String -> String
stringCpDropLeft n s =
    if n <= 0 then
        s

    else
        stringCpSlice n (cpLengthPrim s) s


stringCpDropRight : Int -> String -> String
stringCpDropRight n s =
    if n <= 0 then
        s

    else
        stringCpSlice 0 (cpLengthPrim s - n) s


stringCpLeft : Int -> String -> String
stringCpLeft n s =
    if n < 1 then
        ""

    else
        stringCpSlice 0 n s


stringCpRight : Int -> String -> String
stringCpRight n s =
    let
        len =
            cpLengthPrim s
    in
    if n < 1 then
        ""

    else
        stringCpSlice (len - n) len s


stringCpUncons : String -> Maybe ( Char, String )
stringCpUncons s =
    let
        len =
            cpLengthPrim s
    in
    if len == 0 then
        Nothing

    else
        Just ( cpSlicePrim 0 1 s, stringCpSlice 1 len s )


stringCpAny : (Char -> Bool) -> String -> Bool
stringCpAny f s =
    any f (stringCpToList s)


stringCpAll : (Char -> Bool) -> String -> Bool
stringCpAll f s =
    all f (stringCpToList s)


stringCpFilter : (Char -> Bool) -> String -> String
stringCpFilter f s =
    stringFromList (filter f (stringCpToList s))


stringCpFoldr : (Char -> b -> b) -> b -> String -> b
stringCpFoldr f z s =
    foldr f z (stringCpToList s)


stringCpToLower : String -> String
stringCpToLower s =
    stringFromList (map charToLower (stringCpToList s))


stringCpToUpper : String -> String
stringCpToUpper s =
    stringFromList (map charToUpper (stringCpToList s))


-- A non-empty separator's own bytes are model-neutral (a valid UTF-8 separator
-- matches only on code-point boundaries); the EMPTY separator is where the
-- models differ: elm splits into one entry per CODE POINT.
stringCpSplit : String -> String -> List String
stringCpSplit sep s =
    if byteLengthPrim sep == 0 then
        stringCpToList s

    else
        stringSplit sep s


stringCpIndexes : String -> String -> List Int
stringCpIndexes sub s =
    if byteLengthPrim sub == 0 then
        []

    else
        map (cpIndexOfByte s) (stringIndexes sub s)


-- The code-point index of a BYTE offset that sits on a code-point boundary
-- (every offset stringIndexes returns does).
cpIndexOfByte : String -> Int -> Int
cpIndexOfByte s at =
    cpLengthPrim (byteSlicePrim 0 at s)


stringCpReplace : String -> String -> String -> String
stringCpReplace before after s =
    join after (stringCpSplit before s)


-- ELM'S STABILITY IS THE CONTRACT: `_List_sort`/`_List_sortBy` are
-- Array.prototype.sort, which ECMAScript defines as STABLE, so this is a merge
-- sort that takes the LEFT element on equal keys.  Keys compare with
-- Prelude.compare (UTF-8 byte order for strings — Dict.elm:36-40).
listSort : List comparable -> List comparable
listSort xs =
    listSortBy identity xs


listSortBy : (a -> comparable) -> List a -> List a
listSortBy f xs =
    listMergeSort (\a b -> compare (f a) (f b)) xs


listMergeSort : (a -> a -> Order) -> List a -> List a
listMergeSort cmp xs =
    let
        n =
            length xs
    in
    if n < 2 then
        xs

    else
        listMerge cmp (listMergeSort cmp (take (n // 2) xs)) (listMergeSort cmp (drop (n // 2) xs))


listMerge : (a -> a -> Order) -> List a -> List a -> List a
listMerge cmp xs ys =
    case xs of
        [] ->
            ys

        x :: xr ->
            case ys of
                [] ->
                    xs

                y :: yr ->
                    case cmp x y of
                        GT ->
                            y :: listMerge cmp xs yr

                        _ ->
                            x :: listMerge cmp xr ys


listMap3 : (a -> b -> c -> d) -> List a -> List b -> List c -> List d
listMap3 f xs ys zs =
    case xs of
        x :: xr ->
            case ys of
                y :: yr ->
                    case zs of
                        z :: zr ->
                            f x y z :: listMap3 f xr yr zr

                        [] ->
                            []

                [] ->
                    []

        [] ->
            []


parserIsDigitByte : Int -> Bool
parserIsDigitByte b =
    48 <= b && b <= 57


parserHexValue : Int -> Int
parserHexValue b =
    if 48 <= b && b <= 57 then
        b - 48

    else if 97 <= b && b <= 102 then
        b - 87

    else if 65 <= b && b <= 70 then
        b - 55

    else
        -1


-- The new offset after chomping decimal digits from `offset`: the first
-- non-digit, or the end, so the result is >= the argument.
parserChompBase10 : Int -> String -> Int
parserChompBase10 offset src =
    if parserIsDigitByte (charCode src offset) then
        parserChompBase10 (offset + 1) src

    else
        offset


-- (endOffset, value) after chomping digits that are valid in `base` (2..10).
-- No digit consumed gives (offset, 0), which is exactly what `finalizeInt`
-- tests for before it reports `invalid`.
parserConsumeBase : Int -> Int -> String -> ( Int, Int )
parserConsumeBase base offset src =
    parserConsumeBaseHelp base offset src offset 0


parserConsumeBaseHelp : Int -> Int -> String -> Int -> Int -> ( Int, Int )
parserConsumeBaseHelp base offset src end n =
    let
        b =
            charCode src offset

        v =
            b - 48
    in
    if parserIsDigitByte b && v < base then
        parserConsumeBaseHelp base (offset + 1) src (offset + 1) (n * base + v)

    else
        ( end, n )


-- (endOffset, value) after chomping hex digits, both cases (`0xFF`, `0xff`).
parserConsumeBase16 : Int -> String -> ( Int, Int )
parserConsumeBase16 offset src =
    parserConsumeBase16Help offset src offset 0


parserConsumeBase16Help : Int -> String -> Int -> Int -> ( Int, Int )
parserConsumeBase16Help offset src end n =
    let
        v =
            parserHexValue (charCode src offset)
    in
    if v >= 0 then
        parserConsumeBase16Help (offset + 1) src (offset + 1) (n * 16 + v)

    else
        ( end, n )


-- Is the byte at `offset` the ASCII code `code`?  Out of bounds reads -1, which
-- no caller passes, so the end of the string is False.
parserIsAsciiCode : Int -> Int -> String -> Bool
parserIsAsciiCode code offset src =
    charCode src offset == code


-- Apply the predicate to the Char at `offset` (one byte, deviation 1):
--   -1  past the end, or the predicate said no
--   -2  the predicate said yes and the byte is a newline (`\n`)
--    n  the predicate said yes; n is the offset AFTER the Char
parserIsSubChar : (Char -> Bool) -> Int -> String -> Int
parserIsSubChar isGood offset src =
    let
        b =
            charCode src offset
    in
    if b < 0 then
        -1

    else if isGood (byteCharFromCode b) then
        if b == 10 then
            -2

        else
            offset + 1

    else
        -1


-- Advance (row, col) over the byte range [i, end): a newline starts a new row at
-- column 1, every other byte is one column (deviation 2).
parserWalk : Int -> Int -> Int -> Int -> String -> ( Int, Int )
parserWalk i end row col src =
    if i >= end then
        ( row, col )

    else if charCode src i == 10 then
        parserWalk (i + 1) end (row + 1) 1 src

    else
        parserWalk (i + 1) end row (col + 1) src


parserMatchesAt : String -> Int -> String -> Int -> Int -> Bool
parserMatchesAt sub offset src i n =
    if i >= n then
        True

    else if charCode src (offset + i) == charCode sub i then
        parserMatchesAt sub offset src (i + 1) n

    else
        False


-- Is `sub` at `offset`?  Success: the new offset is offset + length sub and the
-- row/col advance over the matched bytes.  Failure: -1 and the row/col unchanged
-- (both callers pass the state's own row/col to `fromState`, so nothing reads
-- them there).
parserIsSubString : String -> Int -> Int -> Int -> String -> ( Int, Int, Int )
parserIsSubString sub offset row col src =
    let
        n =
            byteLengthPrim sub
    in
    if parserMatchesAt sub offset src 0 n then
        let
            ( r2, c2 ) =
                parserWalk offset (offset + n) row col src
        in
        ( offset + n, r2, c2 )

    else
        ( -1, row, col )


-- The first offset at or after `offset` where `sub` fits.  Success: the match
-- START (it is `bigString.indexOf(sub, offset)` in elm/parser's kernel, so the
-- terminator is NOT consumed) with the row/col advanced PAST the match.  That
-- split is the kernel's own: `_Parser_findSubString` sets
-- `target = newOffset + smallString.length`, walks row/col up to `target`, and
-- then returns `newOffset`.  So `chompUntil "|" |. symbol "|"` leaves the "|"
-- for the `symbol` (the consumer-breaking idiom that used to fail here), and
-- the (row, col) we report is elm's -- past the match, deliberately, because
-- that is the pair the kernel returns.
--
-- Failure: -1 and the row/col advanced to the END of src (deviation 3 -- the
-- kernel walks to `bigString.length` when `indexOf` misses, and so do we).
parserFindSubString : String -> Int -> Int -> Int -> String -> ( Int, Int, Int )
parserFindSubString sub offset row col src =
    parserFindHelp sub (byteLengthPrim sub) offset (byteLengthPrim src - byteLengthPrim sub) row col src


parserFindHelp : String -> Int -> Int -> Int -> Int -> Int -> String -> ( Int, Int, Int )
parserFindHelp sub n i end row col src =
    if i > end then
        let
            ( r2, c2 ) =
                parserWalk i (byteLengthPrim src) row col src
        in
        ( -1, r2, c2 )

    else if parserMatchesAt sub i src 0 n then
        let
            ( r2, c2 ) =
                parserWalk i (i + n) row col src
        in
        ( i, r2, c2 )

    else
        let
            ( r3, c3 ) =
                parserWalk i (i + 1) row col src
        in
        parserFindHelp sub n (i + 1) end r3 c3 src
