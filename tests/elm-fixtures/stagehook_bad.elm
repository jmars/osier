module StageHookBad exposing (emit)

import Staging exposing (Code)

-- H4: THE FAIL-ABILITY HALF of the staging hook — a generator whose emitted
-- text does not typecheck.  The hook's v1 soundness discipline IS the re-check
-- (the text is re-parsed and re-typechecked like any source, so no unsoundness
-- can cross the stage boundary), and a row that only ever emits GOOD text
-- cannot tell that re-check from a bypass.  This module emits a module whose
-- body is a String where its annotation says Int, so the build must fail with
-- the CHECKER'S OWN WORDS — a named type error at a position in the GENERATED
-- text, not a crash and not a silent skip.
--
-- The emitted module is written to the staging dir before the compile, so the
-- text that failed is inspectable after the failure.

emit : String
emit =
    Staging.render (.<module StageHookBadGen exposing (broken)

broken : Int
broken =
    "not an Int"
>.)
