#!/bin/sh
# mock-check-session — THE S3 MOCK PEER: the session-protocol twin of
# mock-check.sh.
#
# The S1 mock is called ONCE PER REQUEST (`sh -c '"$0" "$1"' mock-check.sh
# <doc>`); this one is SPAWNED ONCE and reads `Q<path>` lines from its stdin,
# answering each with exactly ONE JSON line — the protocol
# osier-compiler/src/LspServer.elm speaks in session mode.  It exists so the
# smoke gate can prove the FRONT END's side (framing, coalescing, the ask round
# trip) without paying the real check server's ~39 s corpus load.
#
# Tongue-in-cheek it is also a falsifier: it counts the requests it served and
# exposes the count on its stderr, so "a 200-didChange burst -> exactly 1 Q" is
# measurable from outside the front end (the gate reads OSIER_LSP_MOCK_COUNT).
#
# The answer carries the document's BYTE COUNT and SHA-256 (mock-check.sh's
# oracle), so the gate still proves the handoff was byte-exact.
set -u
COUNT_FILE="${OSIER_LSP_MOCK_COUNT:-}"
# The gate's child-exit probe: the pid this shell was spawned as, written where
# the gate can find it and then polled after `exit` (a session that leaves a
# child behind is a FAIL, and this is how that is measured without guessing from
# /proc).
if [ -n "${OSIER_LSP_MOCK_PID:-}" ]; then
  printf '%s\n' "$$" > "$OSIER_LSP_MOCK_PID"
fi
n=0

while IFS= read -r line; do
  case "$line" in
    Q*)
      f="${line#Q}"
      n=$((n + 1))
      if [ -n "$COUNT_FILE" ]; then
        printf '%s\n' "$n" > "$COUNT_FILE"
      fi
      if [ -f "$f" ]; then
        b=$(wc -c < "$f")
        s=$(sha256sum "$f" | cut -d' ' -f1)
        printf '[{"range":{"start":{"line":0,"character":0},"end":{"line":0,"character":0}},"severity":1,"source":"osier","message":"mock %s bytes sha256 %s"}]\n' "$b" "$s"
      else
        printf '[{"range":{"start":{"line":0,"character":0},"end":{"line":0,"character":0}},"severity":1,"source":"osier","message":"mock: no such file"}]\n'
      fi
      ;;
    *)
      : # an empty line is end-of-stream (the server's own EOF convention)
      ;;
  esac
done

exit 0
