module OursMain exposing (main)

import ParserFixture
import ProbeBasics
import ProbeContainers
import ProbeStrings
import ProbeUnicode


main : String
main =
    ParserFixture.report ++ ProbeBasics.report ++ ProbeStrings.report ++ ProbeUnicode.report ++ ProbeContainers.report
