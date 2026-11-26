module TypedQuoteOpenrender exposing (main)

-- NEGATIVE (L1d U2, N1): OPEN CODE CANNOT REACH TEXT.
--
-- `render : Code {} a -> String` is the ONE-WAY door out of a typed quote, and
-- `{}` is the CLOSED context: a quote whose context records a label — here the
-- reference `.~(Label "x").` binds the context to `{ x : a | b }` — is code that
-- still needs a binder to name `x`. Rendering it would put a free `x` in the
-- text with nothing binding it, which is exactly the hole the context index
-- closes.
--
-- The row pins the NAMED refusal at the application (`open code cannot be
-- rendered: bind x first`), not the unifier's row message: the rule the
-- programmer broke is "render takes closed code", and the context's label is
-- what they have to bind. A compiler whose `render` took `Code ctx a` for any
-- ctx would accept this and red the row.
--
-- The way out is `.[ .\( Label "x" ) -> … ].` (see typedquote_binder_ok).

main : String
main =
    render (.[ .~(Label "x"). ].)
