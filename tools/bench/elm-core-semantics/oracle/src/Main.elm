port module Main exposing (main)

import ParserFixture
import ProbeBasics
import ProbeContainers
import ProbeStrings
import ProbeUnicode


port out : String -> Cmd msg


main : Program () () ()
main =
    Platform.worker
        { init = \_ -> ( (), out (ParserFixture.report ++ ProbeBasics.report ++ ProbeStrings.report ++ ProbeUnicode.report ++ ProbeContainers.report) )
        , update = \_ m -> ( m, Cmd.none )
        , subscriptions = \_ -> Sub.none
        }
