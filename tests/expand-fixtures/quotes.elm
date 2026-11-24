module Quotes exposing (main)

import Staging

-- THE QUOTE: `.< … >.` is raw text with `.~e.` splices, and the desugar is
-- `Staging.quote [ Staging.text "…", Staging.splice e, … ]`. The rewrite puts
-- each text chunk back as an ESCAPED string literal (a quote, a backslash and
-- the three whitespace escapes) and each splice back as the source slice of its
-- expression — parenthesized when it is not an atom, because it is now a
-- function argument.
--
-- A lone `.` and a lone `>` are TEXT to the scanner, not structure, so they
-- must survive as text.


main : String
main =
    let
        plain =
            .< hello world >.

        withSplice =
            .< hello .~name. world >.

        adjacentSplices =
            .< .~a..~b. >.

        emptyTemplate =
            .< >.

        punctuation =
            .< a . b > c >.

        escapes =
            .< "quoted" \ back .~x. tab	here >.

        multiline =
            .< line one
line two .~x. end >.

        spliceAtom =
            .< .~x. >.

        spliceApplication =
            .< .~(f 1 2). >.

        spliceRecordAccess =
            .< .~record.field. >.
    in
    plain
