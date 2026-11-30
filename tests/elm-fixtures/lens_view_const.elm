module LensViewConst exposing (main)

-- POSITIVE (P10) — `view` DERIVED FROM `run`, through the CONST functor.
--
-- THE WALL THIS ROW FLIPS, and why it is two walls and not one. The van
-- Laarhoven derivation of `view` needs `f := Const a`, a PARTIALLY APPLIED
-- constructor (`Const : Type -> Type -> Type`, one argument given), at a
-- `Type -> Type` variable — and before P10 the checker refused it twice over:
--
--   (1) the APPLICATION rule (`Type/Unify.elm`'s rule (ii)) required the
--       written constructor application and the variable's own application to
--       have EQUAL arities, so `f b ~ Const c b` was `cannot unify Const a b
--       with a b` (MEASURED on the base at the `Functor { … }` line below);
--   (2) the kind GUARD (`kindAdmitsBinding`) admitted only a BARE `TCon n []`
--       under a `Type -> …` variable, so the BARE position — `Functor f` at a
--       use site meeting `Functor (Const c)` — was `cannot unify a with
--       LensViewConst.Const a (kind mismatch: a type-constructor variable of
--       kind Type -> Type vs a value type)` (MEASURED on the base at 17:5 of
--       the bare-position probe).
--
-- The reason the guard was that strict is that a `TCon` does NOT carry its
-- constructor's ARITY: `Const a` (a partial application, kind `Type -> Type`)
-- and `List Int` (a saturated application, a value type) are the same shape, so
-- admitting the first would admit the second (`hkt_partial_saturated` is that
-- refusal, pinned). P10 gives the unifier the arity (`Env.ctorArities` ->
-- `Unify.State.ctorArities`) and the guard admits `TCon n args` at kind `k`
-- exactly when `arity(n) - length args == k`: `Const` is 2 and one argument is
-- given (1 == 1), `List` is 1 and one argument is given (0 /= 1).
--
-- WHAT THIS ROW PINS, beyond "it compiles": `view` reads through `run` — the
-- COMPOSABLE encoding — and agrees with the `get` field the library keeps;
-- the composed lens is read the same way, so the Const instantiation is per
-- USE and not shared with the `get` path. The three printed values are
-- `view` (through Const), `get` (the library's own read) and `view` of a
-- COMPOSITION (through Const twice).
--
-- The instance's field body is a NAMED helper (`fmapConst`), not a lambda:
-- MEASURED, the lambda spelling refuses at `type variable a is rigid (from the
-- signature) and cannot be unified with Const a` — the constructor's polytype
-- argument is checked against a skolemised parameter, which is a SEPARATE,
-- PRE-EXISTING wall (it refuses on the base too, with the arity message above);
-- the helper is how the landed library builds its dictionary (`runFor`) and it
-- is what P10 opens.

type Const b a
    = Const b


type Functor f
    = Functor { fmap : (a -> b) -> f a -> f b }


fmapConst : (a -> b) -> Const c a -> Const c b
fmapConst g (Const x) =
    Const x


-- THE INSTANCE AT A PARTIALLY APPLIED CONSTRUCTOR: `Const c` has kind
-- `Type -> Type`, which is what `Functor`'s parameter expects.
functorConst : Functor (Const c)
functorConst =
    Functor { fmap = fmapConst }


getConst : Const b a -> b
getConst (Const x) =
    x


type alias Lens s t a b =
    { run : (type f. Functor f -> (a -> f b) -> s -> f t)
    , get : s -> a
    }


-- THE ROW: `view` from `run`, with `f := Const a`.
view : Lens s t a b -> s -> a
view l s =
    getConst (l.run functorConst (\x -> Const x) s)


type alias Person =
    { name : String, age : Int }


name_ : Lens Person Person String String
name_ =
    { run = \d k p -> case d of Functor r -> r.fmap (\b -> { p | name = b }) (k p.name)
    , get = .name
    }


age_ : Lens Person Person Int Int
age_ =
    { run = \d k p -> case d of Functor r -> r.fmap (\b -> { p | age = b }) (k p.age)
    , get = .age
    }


fst_ : Lens ( a, c ) ( b, c ) a b
fst_ =
    { run = \d k pair -> case d of Functor r -> r.fmap (\b -> ( b, Tuple.second pair )) (k (Tuple.first pair))
    , get = Tuple.first
    }


compose : Lens a b x y -> Lens s t a b -> Lens s t x y
compose l1 l2 =
    { run = \d k s -> l2.run d (\a -> l1.run d k a) s
    , get = \s -> l1.get (l2.get s)
    }


main : String
main =
    let
        p =
            { name = "ada", age = 36 }
    in
    view name_ p
        ++ "|"
        ++ name_.get p
        ++ "|"
        ++ String.fromInt (view (compose age_ fst_) ( p, "x" ))
