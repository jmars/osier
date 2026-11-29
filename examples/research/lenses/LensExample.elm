module LensExample exposing (main)

-- A4 U2 — the lens library as a PROGRAM: two lenses, a composition, the seven
-- laws, and one TYPE-CHANGING use.
--
-- The printed line is the oracle. Every field of it fails if a different seat
-- is wrong:
--
--   36                  view age (jo)                 -- the builder + get
--   7                   view age (set age 7 jo)       -- set at a concrete dictionary
--   37                  view age (over age (+1) jo)   -- over
--   36                  view (compose age fst_) pair  -- composition reads through
--   jo!                 view (compose name snd_) (over ... (++ "!"))  -- composition writes through
--   TTTTTTT             the SEVEN laws              -- view/set, set/view, set/set,
--                                                      over id, over composition,
--                                                      view of a composition,
--                                                      over of a composition
--   n=36                the TYPE-CHANGING lens (`value : Lens (Wrapped a) (Wrapped b) a b`)
--
-- `jo!` is a String and `37` is an Int computed through the same `run`, so a
-- checker that monomorphised ONE instantiation of the field would red the line.

import Lens exposing (Lens, Lens_, compose, lens, over, set, view)


type alias Person =
    { name : String, age : Int }


age : Lens_ Person Int
age =
    lens .age (\p x -> { name = p.name, age = x })


name : Lens_ Person String
name =
    lens .name (\p x -> { name = x, age = p.age })


-- A pair lens, so composition has something to compose INTO.
getFst : ( Person, Person ) -> Person
getFst pair =
    Tuple.first pair


getSnd : ( Person, Person ) -> Person
getSnd pair =
    Tuple.second pair


setFst : ( Person, Person ) -> Person -> ( Person, Person )
setFst pair p =
    ( p, Tuple.second pair )


setSnd : ( Person, Person ) -> Person -> ( Person, Person )
setSnd pair p =
    ( Tuple.first pair, p )


fst_ : Lens_ ( Person, Person ) Person
fst_ =
    lens getFst setFst


snd_ : Lens_ ( Person, Person ) Person
snd_ =
    lens getSnd setSnd


-- THE TYPE-CHANGING LENS: `a` on the way in, `b` on the way out. This is what
-- the four parameters `s t a b` are for; `Lens_` is the s=t, a=b shorthand.
type alias Wrapped a =
    { tag : String, value : a }


value : Lens (Wrapped a) (Wrapped b) a b
value =
    lens .value (\w x -> { tag = w.tag, value = x })


showWrapped : Wrapped String -> String
showWrapped w =
    w.tag ++ "=" ++ w.value


jo : Person
jo =
    { name = "jo", age = 36 }


same : Person -> Person -> Bool
same a b =
    a.name == b.name && a.age == b.age


samePair : ( Person, Person ) -> ( Person, Person ) -> Bool
samePair a b =
    same (Tuple.first a) (Tuple.first b) && same (Tuple.second a) (Tuple.second b)


law : Bool -> String
law v =
    if v then
        "T"

    else
        "F"


main : String
main =
    String.fromInt (view age jo)
        ++ "|"
        ++ String.fromInt (view age (set age 7 jo))
        ++ "|"
        ++ String.fromInt (view age (over age (\x -> x + 1) jo))
        ++ "|"
        ++ String.fromInt (view (compose age fst_) ( jo, jo ))
        ++ "|"
        ++ view (compose name snd_) (over (compose name snd_) (\x -> x ++ "!") ( jo, jo ))
        ++ "|"
        ++ law (view age (set age 7 jo) == 7)
        ++ law (same (set age (view age jo) jo) jo)
        ++ law (same (set age 9 (set age 7 jo)) (set age 9 jo))
        ++ law (same (over age (\x -> x) jo) jo)
        ++ law (same (over age (\x -> x + 1) (over age (\x -> x * 2) jo)) (over age (\x -> x * 2 + 1) jo))
        ++ law (view (compose age fst_) ( jo, jo ) == view age (view fst_ ( jo, jo )))
        ++ law (samePair (over (compose age fst_) (\x -> x + 1) ( jo, jo )) (over fst_ (over age (\x -> x + 1)) ( jo, jo )))
        ++ "|"
        ++ showWrapped (over value String.fromInt { tag = "n", value = 36 })
