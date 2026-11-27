module StageHookNomod exposing (emit)

import Staging exposing (Code)

-- H4: THE DRIVER-LEVEL REFUSAL — a generator that answers text which is not a
-- module.  The hook names the module it writes by the text's own `module
-- <Name>` header, so text without one has no file to be written to and no name
-- for the checker to resolve.  That must be a NAMED refusal (the row pins the
-- sentence), because the alternative — writing it under a guessed name — would
-- put an anonymous fragment into the program's source set.

emit : String
emit =
    Staging.render (.<broken = 1
>.)
