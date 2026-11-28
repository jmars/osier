module UserMidNegzeroRun exposing (main)

-- F5: the end-to-end row for the float literal `-0.0`.  This Osier module
-- calls the mid-c defun `UserMidNegzero.inv` (user-mid-negzero.mid), whose
-- whole body is `1.0 f/ -0.0`.  The printed `-Infinity` is the BEHAVIOURAL
-- proof: IEEE says a positive divided by a negative zero is negative
-- infinity, so a literal whose sign was dropped at parse time (the `0 - f`
-- negation, which is +0 for a zero) or at emit time (`String.fromFloat -0.0`
-- is "0") prints `Infinity` instead.
main =
    UserMidNegzero.inv 0
