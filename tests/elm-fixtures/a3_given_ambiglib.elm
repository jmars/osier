module A3GivenAmbiglib exposing (Show(..), showLib)

-- AUX MODULE for a3_given_ambig (A3 U2): the SHARED class and ONE of the two
-- instances. The class must live in a module both instances can import, which
-- is what makes the ambiguity span TWO modules — the `ambimperr` shape, and the
-- reason the refusal can NAME both.

type Show a
    = Show { show : a -> String }


given showLib : Show Int
showLib =
    Show { show = \n -> "lib" }
