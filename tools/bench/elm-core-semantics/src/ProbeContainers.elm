module ProbeContainers exposing (report)

import Array
import Dict
import Result
import Set
import Tuple


l : String -> String -> String
l name v =
    name ++ "=" ++ v ++ "|"


fi : Int -> String
fi =
    String.fromInt


fs : List Int -> String
fs xs =
    String.join "," (List.map fi xs)


report : String
report =
    String.join ""
        [ l "range1_5" (fs (List.range 1 5))
        , l "range5_1" (fs (List.range 5 1))
        , l "take10" (fs (List.take 10 [ 1, 2 ]))
        , l "take-1" (fs (List.take -1 [ 1, 2 ]))
        , l "drop10" (fs (List.drop 10 [ 1, 2 ]))
        , l "drop-1" (fs (List.drop -1 [ 1, 2 ]))
        , l "indexedMap" (String.join "," (List.map (\( i, v ) -> fi i ++ ":" ++ fi v) (List.indexedMap Tuple.pair [ 7, 8 ])))
        , l "filterMap" (fs (List.filterMap (\x -> if modBy 2 x == 0 then Just x else Nothing) [ 1, 2, 3, 4 ]))
        , l "map2" (fs (List.map2 (+) [ 1, 2 ] [ 10, 20, 30 ]))
        , l "partition" (let ( a, b ) = List.partition (\x -> x > 2) [ 1, 3, 2, 5 ] in
                         fs a ++ "/" ++ fs b)
        , l "concat" (fs (List.concat [ [ 1 ], [ 2, 3 ] ]))
        , l "concatMap" (fs (List.concatMap (\x -> [ x, x ]) [ 1, 2 ]))
        , l "memberNaN" (if List.member 1 [ 1, 2 ] then "T" else "F")
        , l "all" (if List.all (\x -> x > 0) [ 1, 2 ] then "T" else "F")
        , l "any-empty" (if List.any (\x -> x > 0) [] then "T" else "F")
        , l "sum" (fi (List.sum [ 1, 2, 3 ]))
        , l "foldl-order" (String.join "" (List.map fi (List.foldl (::) [] [ 1, 2, 3 ])))
        , l "foldr-order" (String.join "" (List.map fi (List.foldr (::) [] [ 1, 2, 3 ])))
        , l "reverse" (fs (List.reverse [ 1, 2, 3 ]))
        , l "head" (case List.head [ 5 ] of
                        Just x -> fi x
                        Nothing -> "NOTHING")
        , l "length" (fi (List.length [ 1, 2, 3 ]))
        , l "dict-toList" (String.join "," (List.map (\( k, v ) -> fi k ++ ":" ++ fi v) (Dict.toList (Dict.fromList [ ( 3, 30 ), ( 1, 10 ), ( 2, 20 ), ( 1, 99 ) ]))))
        , l "dict-get" (case Dict.get 2 (Dict.fromList [ ( 2, 20 ) ]) of
                            Just v -> fi v
                            Nothing -> "NOTHING")
        , l "dict-remove" (fi (Dict.size (Dict.remove 1 (Dict.fromList [ ( 1, 1 ), ( 2, 2 ) ]))))
        , l "dict-union" (fi (Dict.size (Dict.union (Dict.fromList [ ( 1, 1 ) ]) (Dict.fromList [ ( 1, 2 ), ( 2, 2 ) ]))))
        , l "dict-keys" (fs (Dict.keys (Dict.fromList [ ( 2, 0 ), ( 1, 0 ) ])))
        , l "set-toList" (fs (Set.toList (Set.fromList [ 3, 1, 2, 1 ])))
        , l "set-size" (fi (Set.size (Set.insert 1 (Set.insert 1 Set.empty))))
        , l "set-member" (if Set.member 2 (Set.fromList [ 2 ]) then "T" else "F")
        , l "array-toList" (fs (Array.toList (Array.fromList [ 1, 2, 3 ])))
        , l "array-get-neg" (case Array.get -1 (Array.fromList [ 1, 2 ]) of
                                Just v -> fi v
                                Nothing -> "NOTHING")
        , l "array-slice" (fs (Array.toList (Array.slice -2 -1 (Array.fromList [ 1, 2, 3, 4 ]))))
        , l "array-slice2" (fs (Array.toList (Array.slice -3 100 (Array.fromList [ 1, 2, 3, 4 ]))))
        , l "array-push" (fi (Array.length (Array.push 4 (Array.fromList [ 1, 2 ]))))
        , l "array-foldr" (String.join "" (List.map fi (Array.foldr (::) [] (Array.fromList [ 1, 2, 3 ]))))
        , l "tuple-mapFirst" (Tuple.mapFirst (\x -> x + 1) ( 1, 2 ) |> Tuple.first |> fi)
        , l "result-map" (case Result.map (\x -> x + 1) (Ok 1) of
                            Ok v -> fi v
                            Err _ -> "ERR")
        , l "maybe-withDefault" (fi (Maybe.withDefault 0 (Just 4)))
        , l "eq-records" (if { a = 1 } == { a = 1 } then "T" else "F")
        , l "eq-maybe" (if Just 1 == Just 1 then "T" else "F")

        -- ================= S5: List.sort / sortBy / map3 =================
        -- sort STABILITY is elm's contract (Array.prototype.sort is stable),
        -- so sortBy-stable is the row that catches an unstable port: the two
        -- 0-keyed and the two 1-keyed elements must keep their INPUT order.
        , l "sort-ints" (fs (List.sort [ 3, 1, 2, 1, 3 ]))
        , l "sort-empty" (fs (List.sort []))
        , l "sort-one" (fs (List.sort [ 5 ]))
        , l "sort-strings" (String.join "," (List.sort [ "b", "a", "C", "A", "ab" ]))
        , l "sortBy-len" (String.join "," (List.sortBy String.length [ "aaa", "b", "cc" ]))
        , l "sortBy-stable" (String.join "," (List.map Tuple.second (List.sortBy Tuple.first [ ( 1, "a" ), ( 0, "b" ), ( 1, "c" ), ( 0, "d" ) ])))
        , l "sortBy-neg" (fs (List.sortBy (\x -> 0 - x) [ 1, 3, 2 ]))
        , l "map3" (fs (List.map3 (\a b c -> a + b + c) [ 1, 2 ] [ 10, 20 ] [ 100, 200 ]))
        , l "map3-ragged" (fs (List.map3 (\a b c -> a + b + c) [ 1, 2, 3 ] [ 10 ] [ 100, 200 ]))
        ]
