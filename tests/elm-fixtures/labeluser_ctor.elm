module LabelUserCtor exposing (main)

-- A7c (F2): a user CONSTRUCTOR named `Label` SHADOWS the builtin label TERM
-- `Label "x"` in its own module. Before the fix one constructor had TWO
-- meanings decided by literal-vs-variable: the literal application was typed
-- as the builtin label (and the phase-2 rewrite turned the value into a bare
-- String), while the variable application was the user's — so
-- `case Label "x" of Label s -> s` failed `cannot unify LabelUserCtor.Tag with
-- Label x` although `Label s` compiled.
--
-- Must compile CLEAN and RUN.

type Tag
    = Label String


read : Tag -> String
read t =
    case t of
        Label s ->
            s


mk : String -> Tag
mk s =
    Label s


main : String
main =
    read (Label "x") ++ ":" ++ read (mk "y")
