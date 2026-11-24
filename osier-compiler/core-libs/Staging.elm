module Staging exposing (Code, quote, splice, text)

{-| H1a: the runtime of the user-facing staging surface, as STRING code.

The parser desugars a quoted template (and its splices) into

    Staging.quote [ Staging.text "literal ", Staging.splice e, ... ]

so this module is the whole v1 feature at run time: staged code IS its text
(`type alias Code = String`), and a splice's value is inserted as text.

WHAT THIS IS NOT, said plainly so the name does not over-promise: the checker's
staging DISCIPLINE (`Code τ` as a real type, the ambient-store rule at the
quote boundary) is H2, and the AST-building pair translation is H3.  Neither is
here.  `text` and `splice` are identity because at v1 the only observable
difference between a literal chunk and a hole is WHERE the text came from —
which the DESUGAR already records, and which H2/H3 will turn into typed
constructors.  Replacing these three bodies is the whole H2/H3 change at this
seam; the parser seam does not move.

`quote` is `String.join ""`: one linear buffer, one copy per piece, O(total)
bytes.  That is also why the B3 join fix is this lib's prerequisite — before
it, every piece of a multi-piece join landed at buffer offset 0 and only the
last survived, so a two-chunk template would have come back as its tail.

The desugar names the functions QUALIFIED (`Staging.quote`), so a module opts in
with `import Staging` and gets the ordinary resolution errors when it does not.
This module is NOT part of the fixed corpus list yet (that list lives in
run.js/Main.elm, which another arc holds), so it is compiled as an explicit
source beside the fixture that imports it.
-}


type alias Code =
    String


text : String -> Code
text chunk =
    chunk


splice : Code -> Code
splice code =
    code


quote : List Code -> Code
quote pieces =
    String.join "" pieces
