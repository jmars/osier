module Typelit exposing (floatarg, intarg, flexlit, negfloat, negint)

-- GAP-E E2 — THE LITERAL FLIP, pinned behaviourally (plan.md §2.1's measured
-- trap).
--
-- THE DEFECT THIS CLOSES (MEASURED before the flip): every integer TOKEN was
-- materialized `storew tagNumber; storel n` even when the checker had typed it
-- Float, so `f : Float -> Float; f x = x + 1.0; main = f 3` answered 4.0 only
-- because the VM is tag-directed and PROMOTES (`+ - *` take the f64 arm when
-- either operand is `.float`).  Any consumer that trusted the checker's
-- Float-ness instead — the raw `loadd` of the parameter payload, which is what
-- the monotype half emits — read the i64 bits and answered 1.0, both exit 0.
-- That is why `floatParamsOf` does not exist (plan.md §2.1).
--
-- THE FIX: the CONSTRUCTOR is the type carrier.  A token whose recorded
-- checker type is EXACTLY Float constructs `LFloat`, which `Lower` emits as
-- `storew tagFloat` + the double — the value is tagFloat BY EMIT, so the
-- general rule ("an admitted shape must yield a value the VM tags
-- unconditionally") holds by construction rather than by the VM's promotion.
--
-- WHY EACH ROW DISCRIMINATES:
--   floatarg  the §2.1 shape verbatim: the argument token is Float-typed and
--             the sum is computed natively (`f64 add`), so a token left at
--             tagNumber answers 1.0 — a SILENT wrong double, rc 0.
--   intarg    the negative control: the SAME token at an Int site must stay
--             tagNumber (§2.1's Int half), and the answer is the Int 4.
--   flexlit   an UNANNOTATED literal is a FLEX `number` var — the flip must
--             DENY it (46.3% of the registry slice's literal sites are this
--             shape, the N.elm checker hole's signature).  It answers 3.
--   negfloat  the flip's negation arm: `-3` at a Float site is ONE token
--             negated, and its range is the NEGATION node's.
--   negint    the negation's deny control: `-3` at an Int site.
--
-- THE EXPECTATIONS ARE NODE'S where a float is printed: the runtime renders an
-- integral expansion with the ".0" suffix (runtime.mid's float-printer rule),
-- so `4.0` and `-3.0` are exactly what the value is, and the Int rows print
-- the bare i64.

{-| The §2.1 program: an integer token at a Float parameter.
-}
f : Float -> Float
f x =
    x + 1.0


floatarg : Float
floatarg =
    f 3


{-| The Int twin, so the flip cannot fire there.
-}
g : Int -> Int
g x =
    x + 1


intarg : Int
intarg =
    g 3


{-| A FLEX (unconstrained `number`) literal: DENIED by the flip.
-}
flexlit =
    3


{-| The negation arm, Float-typed.
-}
negfloat : Float
negfloat =
    -3


{-| The negation arm's Int deny control.
-}
negint : Int
negint =
    -3
