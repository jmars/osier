#!/usr/bin/env python3
"""lsp-smoke.py — the S1 GATE for the Osier language server's front end.

ONE command:  python3 tools/lsp/lsp-smoke.py            (defaults to the real
             launcher + the mock peer; --server/--check override either.)

The oracle is BYTE-EXACT JSON-RPC framing (plan S1): every byte the server
writes must be inside a Content-Length frame, and the document bytes the mock
peer says it received must be the bytes the client sent — for ASCII, for a 70 KB
document, for multi-byte UTF-8 sent raw AND as \\uXXXX escapes, for a frame
dribbled one byte at a time, and for two frames coalesced into one write.

THE ONE NAMED RELAXATION (a filed wall, not a fudge): a Platform.program's
driver prints the final MODEL on stdout before it exits 0
(osier-compiler/runtime-roots.mid, the program arm), so after the `exit`
notification the stream carries the model print — `""` + newline — and nothing
else.  The gate asserts exactly those three bytes and prints them as the F-item;
any other byte outside a frame fails.
"""

import hashlib
import json
import os
import select
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))

MODEL_PRINT = b'""\n'  # the wall: the driver prints the model, then exit(0)


class Fail(Exception):
    pass


class Peer:
    """A byte-exact LSP client over the server's stdio."""

    def __init__(self, argv, env):
        self.err = tempfile.NamedTemporaryFile(prefix="lsp-smoke-err-", delete=False)
        self.p = subprocess.Popen(argv, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  stderr=self.err, env=env, bufsize=0)

    # ---- wire ----
    def send_raw(self, data):
        self.p.stdin.write(data)
        self.p.stdin.flush()

    @staticmethod
    def frame(body):
        if isinstance(body, str):
            body = body.encode("utf-8")
        return b"Content-Length: %d\r\n\r\n" % len(body) + body

    def send(self, obj, ensure_ascii=False, indent=None):
        body = json.dumps(obj, ensure_ascii=ensure_ascii, indent=indent).encode("utf-8")
        self.send_raw(self.frame(body))
        return body

    def _read(self, n, deadline, what):
        out = b""
        fd = self.p.stdout.fileno()
        while len(out) < n:
            left = deadline - time.time()
            if left <= 0:
                raise Fail("timeout reading %s (%d/%d bytes)" % (what, len(out), n))
            r, _, _ = select.select([fd], [], [], left)
            if not r:
                continue
            chunk = os.read(fd, n - len(out))
            if not chunk:
                raise Fail("EOF inside %s (%d/%d bytes)" % (what, len(out), n))
            out += chunk
        return out

    def read_frame(self, timeout=60):
        deadline = time.time() + timeout
        headers = []
        while True:
            line = b""
            while not line.endswith(b"\r\n"):
                line += self._read(1, deadline, "a header line")
                if len(line) > 512:
                    raise Fail("header line longer than 512 bytes: %r" % line)
            line = line[:-2]
            if line == b"":
                break
            headers.append(line)
        if len(headers) != 1:
            raise Fail("expected exactly one header, got %r" % headers)
        name, _, value = headers[0].partition(b":")
        if name.lower() != b"content-length":
            raise Fail("unexpected header %r" % headers[0])
        n = int(value.strip())
        body = self._read(n, deadline, "a frame body")
        try:
            return json.loads(body)
        except Exception as exc:
            raise Fail("frame body is not JSON (%s): %r" % (exc, body[:200]))

    def read_rest(self, timeout=30):
        out = b""
        deadline = time.time() + timeout
        fd = self.p.stdout.fileno()
        while True:
            left = deadline - time.time()
            if left <= 0:
                raise Fail("timeout waiting for EOF (saw %r)" % out)
            r, _, _ = select.select([fd], [], [], left)
            if not r:
                continue
            chunk = os.read(fd, 65536)
            if not chunk:
                return out
            out += chunk

    def finish(self, timeout=20):
        rest = self.read_rest(timeout)
        try:
            rc = self.p.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            self.p.kill()
            raise Fail("server did not exit within %ds" % timeout)
        self.err.close()
        with open(self.err.name, "rb") as fh:
            err = fh.read()
        os.unlink(self.err.name)
        return rc, rest, err


# ------------------------------------------------------------------ helpers

def uri_diag(uri, text):
    """What the mock peer must say about `text` (mock-check.sh's own format)."""
    b = text.encode("utf-8")
    return [{
        "range": {"start": {"line": 0, "character": 0},
                  "end": {"line": 0, "character": 0}},
        "severity": 1,
        "source": "osier",
        "message": "mock %d bytes sha256 %s" % (len(b), hashlib.sha256(b).hexdigest()),
    }]


def expect_diagnostics(peer, uri, text, what, sha_only=None):
    note = peer.read_frame()
    if note.get("method") != "textDocument/publishDiagnostics":
        raise Fail("%s: expected publishDiagnostics, got %s" % (what, note.get("method")))
    params = note.get("params") or {}
    if params.get("uri") != uri:
        raise Fail("%s: uri %r != %r" % (what, params.get("uri"), uri))
    want = uri_diag(uri, text)
    got = params.get("diagnostics")
    if got != want:
        raise Fail("%s: diagnostics %r != %r" % (what, got, want))


BIG = None


def big_document():
    """>70 KB, with quotes, backslashes, a literal `"text"`/`"uri"` key pair
    inside the document (the scanner must never read it as a key) and
    multi-byte UTF-8."""
    global BIG
    if BIG is None:
        lines = ["module Big exposing (all)"]
        for i in range(1400):
            lines.append(
                'line%d = "é %d — \\"q\\" \\\\ \\t 中文 ✓ 😀" ++ "text" ++ "uri"' % (i, i)
            )
        BIG = "\n".join(lines) + "\n"
    return BIG


# ------------------------------------------------------------------- the arms

def run(server, check):
    results = []

    def arm(name):
        def deco(fn):
            results.append((name, fn))
            return fn
        return deco

    env = dict(os.environ)
    env["OSIER_LSP_MOCK"] = check
    env["AOTRUN_ARGV"] = "1"

    peer = Peer([server], env)
    state = {"t0": time.time()}

    @arm("initialize -> capabilities (id echoed verbatim)")
    def _init():
        peer.send({"jsonrpc": "2.0", "id": 1, "method": "initialize",
                   "params": {"processId": None, "rootUri": None, "capabilities": {}}})
        r = peer.read_frame()
        if r.get("jsonrpc") != "2.0" or r.get("id") != 1:
            raise Fail("bad envelope: %r" % r)
        caps = (r.get("result") or {}).get("capabilities") or {}
        if caps.get("textDocumentSync") != 1:
            raise Fail("textDocumentSync != 1 (full sync): %r" % caps)

    @arm("initialized notification -> silence")
    def _initialized():
        peer.send({"jsonrpc": "2.0", "method": "initialized", "params": {}})

    @arm("didOpen -> publishDiagnostics carrying the peer's line")
    def _didopen():
        text = open(os.path.join(HERE, "fixtures", "good.elm"), encoding="utf-8").read()
        uri = "file:///tmp/osier-lsp-smoke/good.elm"
        peer.send({"jsonrpc": "2.0", "method": "textDocument/didOpen",
                   "params": {"textDocument": {"uri": uri, "languageId": "elm",
                                               "version": 1, "text": text}}})
        expect_diagnostics(peer, uri, text, "didOpen")

    @arm("didChange (full text) -> the NEW text reaches the peer")
    def _didchange():
        text = open(os.path.join(HERE, "fixtures", "bad-type.elm"), encoding="utf-8").read()
        uri = "file:///tmp/osier-lsp-smoke/good.elm"
        peer.send({"jsonrpc": "2.0", "method": "textDocument/didChange",
                   "params": {"textDocument": {"uri": uri, "version": 2},
                              "contentChanges": [{"text": text}]}})
        expect_diagnostics(peer, uri, text, "didChange")

    @arm("didClose -> EMPTY diagnostics for that uri")
    def _didclose():
        uri = "file:///tmp/osier-lsp-smoke/good.elm"
        peer.send({"jsonrpc": "2.0", "method": "textDocument/didClose",
                   "params": {"textDocument": {"uri": uri}}})
        note = peer.read_frame()
        if (note.get("params") or {}).get("uri") != uri:
            raise Fail("didClose uri mismatch: %r" % note)
        if (note.get("params") or {}).get("diagnostics") != []:
            raise Fail("didClose published non-empty diagnostics: %r" % note)

    @arm("70 KB document (UTF-8, quotes, backslashes, a literal \"text\":\"uri\" inside)")
    def _big():
        text = big_document()
        uri = "file:///tmp/osier-lsp-smoke/big.elm"
        peer.send({"jsonrpc": "2.0", "method": "textDocument/didOpen",
                   "params": {"textDocument": {"uri": uri, "languageId": "elm",
                                               "version": 1, "text": text}}})
        expect_diagnostics(peer, uri, text, "70KB")

    @arm("multi-byte UTF-8: raw and \\uXXXX escapes reach the peer as the SAME bytes")
    def _escapes():
        text = 'a é 中 😀 "q" \\ \t\nend\n'
        uri = "file:///tmp/osier-lsp-smoke/é中😀.elm"
        for ensure_ascii in (False, True):
            peer.send({"jsonrpc": "2.0", "method": "textDocument/didChange",
                       "params": {"textDocument": {"uri": uri, "version": 3},
                                  "contentChanges": [{"text": text}]}},
                      ensure_ascii=ensure_ascii)
            expect_diagnostics(peer, uri, text, "escapes(ensure_ascii=%s)" % ensure_ascii)

    @arm("pretty-printed body (newlines inside the frame) -> same document")
    def _pretty():
        text = "module Pretty exposing (x)\n\nx =\n    1\n"
        uri = "file:///tmp/osier-lsp-smoke/pretty.elm"
        peer.send({"jsonrpc": "2.0", "method": "textDocument/didOpen",
                   "params": {"textDocument": {"uri": uri, "languageId": "elm",
                                               "version": 1, "text": text}}},
                  indent=2)
        expect_diagnostics(peer, uri, text, "pretty")

    @arm("frame dribbled ONE BYTE AT A TIME")
    def _dribble():
        text = "module Dribble exposing (x)\n\nx =\n    \"slow\"\n"
        uri = "file:///tmp/osier-lsp-smoke/dribble.elm"
        body = json.dumps({"jsonrpc": "2.0", "method": "textDocument/didOpen",
                           "params": {"textDocument": {"uri": uri, "languageId": "elm",
                                                       "version": 1, "text": text}}}).encode()
        frame = b"Content-Length: %d\r\n\r\n" % len(body) + body
        for i in range(len(frame)):
            peer.send_raw(frame[i:i + 1])
        expect_diagnostics(peer, uri, text, "dribble")

    @arm("TWO frames in ONE write -> two notifications, in order")
    def _coalesced():
        text_a = "module CoalescedA exposing (x)\n\nx =\n    1\n"
        text_b = "module CoalescedB exposing (x)\n\nx =\n    2\n"
        uri = "file:///tmp/osier-lsp-smoke/coalesced.elm"
        blob = b""
        for text in (text_a, text_b):
            body = json.dumps({"jsonrpc": "2.0", "method": "textDocument/didChange",
                               "params": {"textDocument": {"uri": uri, "version": 4},
                                          "contentChanges": [{"text": text}]}}).encode()
            blob += b"Content-Length: %d\r\n\r\n" % len(body) + body
        peer.send_raw(blob)
        expect_diagnostics(peer, uri, text_a, "coalesced[0]")
        expect_diagnostics(peer, uri, text_b, "coalesced[1]")

    @arm("EMPTY document -> 0 bytes reach the peer (writeFile of \"\")")
    def _empty():
        uri = "file:///tmp/osier-lsp-smoke/empty.elm"
        peer.send({"jsonrpc": "2.0", "method": "textDocument/didOpen",
                   "params": {"textDocument": {"uri": uri, "languageId": "elm",
                                               "version": 1, "text": ""}}})
        expect_diagnostics(peer, uri, "", "empty document")

    @arm("STRING id -> echoed verbatim (quotes and all)")
    def _string_id():
        peer.send({"jsonrpc": "2.0", "id": "abc-1", "method": "initialize",
                   "params": {"capabilities": {}}})
        r = peer.read_frame()
        if r.get("id") != "abc-1":
            raise Fail("string id not echoed verbatim: %r" % r)

    @arm("200 didChange requests -> all answered (wall per request printed)")
    def _repeat():
        text = "\n".join("v%d = %d" % (i, i) for i in range(400)) + "\n"
        uri = "file:///tmp/osier-lsp-smoke/repeat.elm"
        t0 = time.time()
        for i in range(200):
            peer.send({"jsonrpc": "2.0", "method": "textDocument/didChange",
                       "params": {"textDocument": {"uri": uri, "version": 10 + i},
                                  "contentChanges": [{"text": text}]}})
            expect_diagnostics(peer, uri, text, "repeat[%d]" % i)
        per = (time.time() - t0) * 1000 / 200
        print("    200 requests, %.1f ms per request (one temp write + one exec)" % per)

    @arm("unknown REQUEST -> -32601 MethodNotFound with the id")
    def _unknown():
        peer.send({"jsonrpc": "2.0", "id": 7, "method": "textDocument/hover",
                   "params": {}})
        r = peer.read_frame()
        if r.get("id") != 7 or (r.get("error") or {}).get("code") != -32601:
            raise Fail("expected -32601 for id 7, got %r" % r)

    @arm("shutdown -> result null")
    def _shutdown():
        peer.send({"jsonrpc": "2.0", "id": 2, "method": "shutdown"})
        r = peer.read_frame()
        if r.get("id") != 2 or "result" not in r or r["result"] is not None:
            raise Fail("bad shutdown response: %r" % r)

    @arm("exit -> clean exit 0; only the model print outside frames")
    def _exit():
        peer.send({"jsonrpc": "2.0", "method": "exit"})
        rc, rest, err = peer.finish()
        if rc != 0:
            raise Fail("exit code %r (stderr %r)" % (rc, err[-400:]))
        if err.strip():
            raise Fail("unexpected stderr: %r" % err[-400:])
        if rest not in (MODEL_PRINT, b""):
            raise Fail("bytes outside a frame after exit: %r" % rest)
        print("    the model print at exit: %r (the F-item)" % rest)

    failed = 0
    for name, fn in results:
        t = time.time()
        try:
            fn()
            print("PASS %-70s %6.1f ms" % (name, (time.time() - t) * 1000))
        except Fail as exc:
            failed += 1
            print("FAIL %-70s %s" % (name, exc))
        except Exception as exc:  # a broken pipe etc. is a failure, not a crash
            failed += 1
            print("FAIL %-70s %s: %s" % (name, type(exc).__name__, exc))

    print("")
    print("total %d arms, %d failed, %.1f ms wall"
          % (len(results), failed, (time.time() - state["t0"]) * 1000))
    return 1 if failed else 0


def main(argv):
    server = os.path.join(HERE, "osier-lsp")
    check = os.path.join(HERE, "mock-check.sh")
    i = 1
    while i < len(argv):
        if argv[i] == "--server":
            server = os.path.abspath(argv[i + 1])
            i += 2
        elif argv[i] == "--check":
            check = os.path.abspath(argv[i + 1])
            i += 2
        else:
            sys.stderr.write("usage: lsp-smoke.py [--server PATH] [--check PATH]\n")
            return 2
    if not os.access(server, os.X_OK):
        sys.stderr.write("lsp-smoke: no executable server at %s\n" % server)
        return 2
    if not os.access(check, os.X_OK):
        sys.stderr.write("lsp-smoke: no executable check peer at %s\n" % check)
        return 2
    return run(server, check)


if __name__ == "__main__":
    sys.exit(main(sys.argv))
