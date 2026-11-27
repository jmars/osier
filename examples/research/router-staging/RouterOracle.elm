module RouterOracle exposing (main)

-- ROUTERGEN U3 — THE ORACLE: the generated dispatch against the hand-written
-- twin, path by path, in ONE native binary.
--
-- `routeHand` below is the router a programmer writes by hand — the boilerplate
-- this directory removes — and it is written from the route list's own meaning,
-- not from RouterGen's text.  This module runs both over the same paths and
-- compares each answer as an exact String (`verdict`), the LinksOracle pattern:
-- two independent derivations that agree by construction are only equal if they
-- are both right, so a generator that dropped a segment, mis-ordered an arm or
-- rendered a param with the wrong conversion prints `diff:<got>/<want>` here
-- even when each value is individually plausible.
--
-- The comparison is `==` on the Strings (structural equality), so a `diff` is
-- never a silent pass.  The table is checked too, at a LITERAL label
-- (`getField (Label "user") table "42"`, the A7b tie the consumer spends): the
-- generated table field and the twin must agree on the same path.
--
-- This module is STAGE 2: it imports `RouterEmit`, which did not exist before
-- the build started, and the compiler has re-parsed and re-typechecked that
-- text before this file compiles with it.

import RouterEmit exposing (route, table)


main : String
main =
    "user=" ++ verdict (route "/user/42") (routeHand "/user/42")
        ++ ":index=" ++ verdict (route "/index") (routeHand "/index")
        ++ ":miss=" ++ verdict (route "/nope") (routeHand "/nope")
        ++ ":table=" ++ verdict (getField (Label "user") table "42") (routeHand "/user/42")


verdict : String -> String -> String
verdict got want =
    if got == want then
        "ok"

    else
        "diff:" ++ got ++ "/" ++ want


-- THE HAND-WRITTEN TWIN: one case arm per route, the segment split and the
-- digit conversion spelled out.  Same subset surface as the generated text
-- (String's slice/dropLeft/isEmpty/length/toList/fromInt, Char.toCode,
-- List.foldl): no dotted `String.split`, no floats, no Platform shapes.
routeHand : String -> String
routeHand path =
    case handSplit path of
        "index" :: [] ->
            "index"

        "user" :: id :: [] ->
            "user " ++ String.fromInt (handInt id)

        _ ->
            "404"


handSplit : String -> List String
handSplit s =
    if String.isEmpty s then
        []

    else if String.startsWith "/" s then
        handSplit (String.dropLeft 1 s)

    else
        let
            seg =
                handSegment s
        in
        seg :: handSplit (String.dropLeft (String.length seg) s)


handSegment : String -> String
handSegment s =
    if String.isEmpty s then
        ""

    else if String.startsWith "/" s then
        ""

    else
        String.slice 0 1 s ++ handSegment (String.dropLeft 1 s)


handInt : String -> Int
handInt s =
    List.foldl (\c acc -> acc * 10 + (Char.toCode c - 48)) 0 (String.toList s)
