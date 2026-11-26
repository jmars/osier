module Handler exposing (main)

-- RANK-2 U3 (A2) — THE TROUT-SHAPED HANDLER, RUN NATIVELY.
--
-- The shape this example is about is trout's handler continuation: a handler
-- combinator takes the *handler direction* as an argument and uses it at every
-- route grammar its alternatives carry, while the alternatives themselves are
-- typed independently.  `Desc a` is the route grammar indexed by the payload it
-- yields (the trout kernel probe's `Desc a`, reduced to the four constructors
-- this example needs: an Int literal, an Int sum, a text leaf and a text
-- concatenation); `Alt r` is the small GADT of route alternatives, indexed by
-- the handler's answer type `r`.
--
-- THE RANK-2 PARAMETER.  `apply`'s first argument is
--
--     type a. Desc a -> String
--
-- a nested `type` binder in ARGUMENT position — the one position A2's checker
-- admits (the plan's D2: field/result/let polytypes are parked as A2b and
-- refused by name).  Inside `apply` the parameter is used at TWO DIFFERENT
-- `Desc` instantiations: `Desc Int` in the `IntAlt` branch and `Desc String` in
-- the `StrAlt` branch.  That is the rank-2 unlock, and it is what a rank-1
-- signature cannot do: `(Desc Int -> String)` alone would refuse the `StrAlt`
-- branch with the unifier's own words (`cannot unify Int with String`), which is
-- P5's wall.  Each use site instantiates the binder with FRESH flexible
-- variables, so the two branches do not have to agree.
--
-- The argument is CHECKED, not inferred: `show` (a `type a.` locally-abstract
-- function, so it is polymorphic on its own) meets the SKOLEMIZED binder, so
-- the checker proves it works at every `Desc` index rather than at whichever
-- one inference happened to pick.  `main` passes `show` and the native binary
-- prints one line whose two halves are the two differently-typed payloads:
-- `(1 + 2)` evaluated as an Int, `hi!` concatenated as a String.
--
-- The recursion passes the polymorphic parameter ALONG (`apply renderAt rest`),
-- which is the plan's §8-(vi) shape: a callee's rank-2 pattern variable is
-- itself a polytype, so it is flex-instantiated before it is checked against
-- the next call's skolems.  A checker that only handled the first use would
-- refuse the second alternative.
--
-- THE PARAMETER'S NAME — A FIXED COMPILER FINDING (kept as the record).  When
-- this example was written the Application arm routed every call whose head was
-- SYNTACTICALLY named `render` through the PLAIN path (`isRenderRef`), and
-- `applyTypesPlain` has no rank-2 head arm — so naming this parameter `render`
-- REFUSED the sound program with `err type error at 109:29: apply non-function
-- / cannot apply (type a. Handler.Desc a -> String) to an argument`, while the
-- same program with the parameter renamed COMPILED.  The check is now
-- RESOLUTION-based (a local or top-level binding named `render` is an ordinary
-- variable; only the BUILTIN `Prelude.render` takes the plain path), and
-- `tests/elm-fixtures/rank2_render_name.elm` pins the `render` spelling
-- compiling and running natively.  This example still says `renderAt`: the
-- fixture is the row that would move if the rule regressed, and keeping the
-- example's spelling puts no weight on it.


-- THE ROUTE GRAMMAR: `Desc a` is a description of a payload of type `a`.
type Desc a
    = Lit : Int -> Desc Int
    | Add : Desc Int -> Desc Int -> Desc Int
    | Txt : String -> Desc String
    | Cat : Desc String -> Desc String -> Desc String


-- THE ALTERNATIVES: one route name, the payload description, and the
-- continuation that projects the payload into the handler's answer.  The index
-- is the ANSWER type (`Alt String`), so a handler is `List (Alt String) ->
-- String`; the payload's type is existentially bound per alternative, which is
-- exactly why the renderer has to be polymorphic.
type Alt r
    = IntAlt : String -> Desc Int -> (Int -> r) -> Alt r
    | StrAlt : String -> Desc String -> (String -> r) -> Alt r


-- THE PAYLOAD EVALUATOR: the generic twin of the renderer, a rank-1
-- `type a.` locally-abstract function.  Each branch discharges its own index
-- (`Lit`/`Add` give `a ~ Int`, `Txt`/`Cat` give `a ~ String`).
eval : type a. Desc a -> a
eval d =
    case d of
        Lit n ->
            n

        Add x y ->
            eval x + eval y

        Txt s ->
            s

        Cat x y ->
            eval x ++ eval y


-- THE HANDLER DIRECTION this example hands to `apply`: a `type a.` function,
-- so it is usable at every `Desc` instantiation.  (Its own signature is a
-- HEAD `type` binder, the pre-existing locally-abstract form; the rank-2 part
-- is `apply`'s argument position below.)
show : type a. Desc a -> String
show d =
    case d of
        Lit n ->
            String.fromInt n

        Add x y ->
            "(" ++ show x ++ " + " ++ show y ++ ")"

        Txt s ->
            "<" ++ s ++ ">"

        Cat x y ->
            "(" ++ show x ++ " ++ " ++ show y ++ ")"


-- THE HANDLER COMBINATOR.  `renderAt` is rank-2; the two branches use it at
-- `Desc Int` and `Desc String`, and each alternative's continuation projects
-- its payload with `eval` at that same index.
apply : (type a. Desc a -> String) -> List (Alt String) -> String
apply renderAt alts =
    case alts of
        [] ->
            ""

        IntAlt route desc k :: rest ->
            route ++ "=" ++ renderAt desc ++ "=>" ++ k (eval desc) ++ ";" ++ apply renderAt rest

        StrAlt route desc k :: rest ->
            route ++ "=" ++ renderAt desc ++ "=>" ++ k (eval desc) ++ ";" ++ apply renderAt rest


main : String
main =
    apply show
        [ IntAlt "/sum" (Add (Lit 1) (Lit 2)) String.fromInt
        , StrAlt "/greet" (Cat (Txt "hi") (Txt "!")) (\s -> s)
        ]
