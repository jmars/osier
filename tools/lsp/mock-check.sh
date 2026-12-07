#!/bin/sh
# THE S1 CHECK-SERVER PEER (a mock).  The front end writes the document to a
# temp file and runs this with the PATH; it answers with exactly ONE JSON line:
# the diagnostics ARRAY that belongs inside textDocument/publishDiagnostics.
#
# The message carries the document's BYTE COUNT and SHA-256 so the gate
# (tools/lsp/lsp-smoke.py) can prove the handoff was BYTE-EXACT — for a 70 KB
# document and for multi-byte UTF-8 content as well as ASCII.  When the real
# check server (S2) replaces this, the gate keeps the same oracle: the peer
# states what bytes it saw.
#
# Called as:  sh -c '"$0" "$1"' <this script> <document path>
set -eu
f="$1"
n=$(wc -c < "$f")
s=$(sha256sum "$f" | cut -d' ' -f1)
printf '[{"range":{"start":{"line":0,"character":0},"end":{"line":0,"character":0}},"severity":1,"source":"osier","message":"mock %s bytes sha256 %s"}]' "$n" "$s"
