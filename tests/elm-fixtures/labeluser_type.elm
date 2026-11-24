module LabelUserType exposing (main)

-- A7c (F2): a USER type named `Label` SHADOWS the builtin `Label : KLabel ->
-- KType` in its own module (Elm's shadowing rule). Before the fix the
-- annotation `Label a` here compiled as the BUILTIN, so the call failed
-- `cannot unify LabelUserType.Label a with Label a` — at a site far from the
-- definition, with nothing in the message naming the shadowing.
--
-- Must compile CLEAN and RUN.

type Label a
    = Mk a


unwrap : Label a -> a
unwrap lbl =
    case lbl of
        Mk x ->
            x


main : String
main =
    String.fromInt (unwrap (Mk 5))
