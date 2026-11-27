module A3GivenWildcardlib exposing (Show(..), showLib)

-- AUX MODULE for a3_given_wildcard (A3 U4): the CLASS and ONE instance, both
-- exposed BY NAME in the header (`Show(..)` and `showLib`), so the importer
-- COULD name them. The fixture's point is that it does not: it writes
-- `import A3GivenWildcardlib exposing (..)`, and the instance must still not
-- become a candidate.

type Show a
    = Show { show : a -> String }


given showLib : Show Int
showLib =
    Show { show = \n -> "lib" }
