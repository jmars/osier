module ParserFixture exposing (report)

import Char
import Set
import Parser exposing ((|.), (|=), Parser)


l : String -> String -> String
l name v =
    name ++ "=" ++ v ++ "|"


fi : Int -> String
fi =
    String.fromInt


cps : String -> String
cps s =
    String.join "," (List.map (\c -> fi (Char.toCode c)) (String.toList s))


res : Parser a -> String -> (a -> String) -> String
res p src render =
    case Parser.run p src of
        Ok v ->
            render v

        Err _ ->
            "ERR"


resS : Parser a -> String -> String
resS p src =
    res p src (\_ -> "OK")


pair : Parser ( Int, Int )
pair =
    Parser.succeed Tuple.pair
        |. Parser.symbol "{"
        |= Parser.int
        |. Parser.symbol ","
        |= Parser.int
        |. Parser.symbol "}"


chomped : Parser String
chomped =
    Parser.getChompedString (Parser.chompWhile (\c -> c /= ' '))


report : String
report =
    String.join ""
        [ l "int" (res Parser.int "123" fi)
        , l "int-neg" (res Parser.int "-42" fi)
        , l "int-bad" (resS Parser.int "1x")
        , l "float" (res Parser.float "3.5" String.fromFloat)
        , l "number" (res (Parser.number { int = Just identity, hex = Nothing, octal = Nothing, binary = Nothing, float = Just round }) "1.5e3" fi)
        , l "symbol" (resS (Parser.symbol "ab") "ab")
        , l "keyword" (resS (Parser.keyword "if") "if")
        , l "variable" (res (Parser.variable { start = Char.isLower, inner = Char.isAlphaNum, reserved = Set.empty }) "ab1" identity)
        , l "succeed" (res (Parser.succeed 7) "" fi)
        , l "pair" (res pair "{12,34}" (\( a, b ) -> fi a ++ "," ++ fi b))
        , l "oneOf" (res (Parser.oneOf [ Parser.int, Parser.map (\_ -> 0) Parser.float ]) "5" fi)
        , l "andThen" (res (Parser.andThen (\_ -> Parser.int) (Parser.succeed ())) "9" fi)
        , l "lazy" (res (Parser.lazy (\_ -> Parser.int)) "8" fi)
        , l "backtrackable" (res (Parser.backtrackable (Parser.symbol "ab")) "ab" (\_ -> "OK"))
        , l "spaces" (resS (Parser.spaces) "   ")
        , l "lineComment" (resS (Parser.lineComment "#") "# hi")
        , l "multiComment" (resS (Parser.multiComment "/*" "*/" Parser.NotNestable) "/* hi */")
        , l "chomped" (res chomped "abc def" cps)
        , l "chompWhile-empty" (res chomped " abc" cps)
        , l "chompUntil" (res (Parser.getChompedString (Parser.chompUntil "-")) "ab-cd" cps)
        , l "chompUntil-b" (res (Parser.getChompedString (Parser.chompUntil "b")) "abc" cps)
        , l "chompUntil-z" (res (Parser.getChompedString (Parser.chompUntil "z")) "ab" cps)
        , l "chompUntil-cd" (res (Parser.getChompedString (Parser.chompUntil "cd")) "abcd" cps)
        , l "chompUntilEndOr" (res (Parser.getChompedString (Parser.chompUntilEndOr "-")) "ab" cps)
        , l "until-then-symbol" (resS (Parser.succeed () |. Parser.chompUntil "|" |. Parser.symbol "|" |. Parser.end) "abc|")
        , l "until-offset" (res (Parser.succeed identity |. Parser.chompUntil "|" |= Parser.getOffset) "abc|" fi)
        , l "chompIf" (res (Parser.getChompedString (Parser.chompIf (\c -> c == 'x'))) "x1" cps)
        , l "mapChompedString" (res (Parser.mapChompedString (\s _ -> s) (Parser.chompIf (\c -> c == 'x'))) "x" cps)
        , l "loop" (res (Parser.loop 0 loopHelp) "abc" fi)
        , l "sequence" (res (Parser.sequence { start = "[", separator = ",", end = "]", spaces = Parser.spaces, item = Parser.int, trailing = Parser.Forbidden }) "[1, 2]" (\xs -> String.join "," (List.map fi xs)))
        , l "row-col-offs" (res offsetP "ab\ncd" identity)
        , l "getSource" (res (Parser.getSource) "abc" cps)
        , l "problem" (resS (Parser.problem "no") "")
        , l "end" (resS (Parser.end) "")
        , l "utf8-chomp" (res (Parser.getChompedString (Parser.chompWhile (\c -> c /= ' '))) "héllo world" cps)
        , l "utf8-offset" (res offsetAfterUtf8 "é!" identity)
        , l "utf8-slice" (res (Parser.mapChompedString (\s _ -> s) (Parser.chompWhile (\c -> c /= '!'))) "é!" cps)
        ]


offsetAfterUtf8 : Parser String
offsetAfterUtf8 =
    Parser.succeed identity
        |. Parser.chompIf (\_ -> True)
        |= Parser.getOffset
        |> Parser.map fi


offsetP : Parser String
offsetP =
    Parser.succeed (\pos off -> fi (Tuple.first pos) ++ "," ++ fi (Tuple.second pos) ++ "," ++ fi off)
        |= Parser.getPosition
        |= Parser.getOffset


loopHelp : Int -> Parser (Parser.Step Int Int)
loopHelp n =
    Parser.chompIf (\_ -> True)
        |> Parser.map (\_ -> Parser.Loop (n + 1))
