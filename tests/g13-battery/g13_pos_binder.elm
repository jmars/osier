module G13PosBinder exposing (main)

main : String
main =
    render (.[ .\( Label "x" ) -> .~(Label "x"). + 1 ].)
