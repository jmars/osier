module Staging exposing (Code, quote, render, splice, text)

{-| H1a: the runtime of the user-facing staging surface, as OPAQUE code.

The parser desugars a quoted template (and its splices) into

    Staging.quote [ Staging.text "literal ", Staging.splice e, ... ]

so this module is the whole v1 feature at run time: staged code IS its text, but
the text is carried in a NOMINAL type whose constructor is NOT exposed.  That is
the owner's directive made structural — `Code` is not a `String`, so no String
operation compiles on it:

  * `Staging.text : String -> Code` is the ONLY String -> Code door (a splice's
    value at v1 is text, so a raw template's holes go through it);
  * `Staging.quote : List Code -> Code` is piece COMPOSITION — the old
    `String.join ""` with the join done inside the type, which is why a template
    whose pieces were built by `++` no longer typechecks;
  * `Staging.splice : Code -> Code` stays identity: at v1 the only observable
    difference between a literal chunk and a hole is WHERE the text came from,
    which the DESUGAR already records;
  * `Staging.render : Code -> String` is the ONE-WAY OBSERVER, and the only way
    text gets out.  A `--stage` entry answers `Staging.render (.< … >.)`; the
    typed level's own `render : Code {} a -> String` is a DIFFERENT builtin (see
    below) and is untouched.

WHAT THIS IS NOT, said plainly so the name does not over-promise: the checker's
staging DISCIPLINE (`Code τ` as a real type, the ambient-store rule at the quote
boundary) is H2, and the AST-building pair translation is H3.  Neither is here.
The typed `Code ctx τ` is a BUILTIN type, switched off for any module whose own
or bare types name `Code` (src/Type/Env.elm, `codeBuiltinIn`), so this module's
`Code` and the typed one are separate types by construction and there is no
bridge raw -> typed; typed -> raw is `Staging.text (render x)` at a raw splice.
Replacing these bodies (and the representation, which is free because the
constructor is private) is the whole H2/H3 change at this seam; the parser seam
does not move.

`quote` is one linear buffer, one copy per piece, O(total) bytes — `String.join`
inside the type, so the B3 join fix remains this lib's prerequisite (before it,
every piece of a multi-piece join landed at buffer offset 0 and only the last
survived).

The desugar names the functions QUALIFIED (`Staging.quote`), so a module opts in
with `import Staging` and gets the ordinary resolution errors when it does not.
This module is NOT part of the fixed corpus list yet (that list lives in
run.js/Main.elm, which another arc holds), so it is compiled as an explicit
source beside the fixture that imports it.
-}


type Code
    = Code String


text : String -> Code
text chunk =
    Code chunk


splice : Code -> Code
splice code =
    code


quote : List Code -> Code
quote pieces =
    Code (ByteString.join "" (List.map unwrap pieces))


{-| The private view of the payload: what `quote` joins and `render` answers.
Not exposed — a module outside this one cannot take a `Code` apart.
-}
unwrap : Code -> String
unwrap (Code string) =
    string


render : Code -> String
render code =
    unwrap code
