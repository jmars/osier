#!/usr/bin/env python3
"""lsp-smoke.py — the S3 GATE for the Osier language server.

ONE command:  python3 tools/lsp/lsp-smoke.py

TWO SESSIONS, because they prove different things and cost very different
amounts:

  A. THE MOCK SESSION (tools/lsp/mock-check-session.sh): the 16 S1 arms, byte
     for byte — framing, escapes, a 70 KB document, a dribbled frame, two frames
     in one write — plus the S3 arms that only the mock can answer exactly: a
     200-didChange burst must cost EXACTLY ONE `Q`, and the spawned child must
     be gone after `exit`.  The mock is cheap, so this session is the framing
     oracle and the coalescing counter.

  B. THE REAL SESSION (tools/lsp/check-session, the compiler's own check server
     spawned ONCE): the positionEncoding claim verified END TO END — didOpen the
     emoji fixture and expect character 12, the UTF-16 unit count — and per-arm
     timings AFTER the one-off corpus load, which is the point of S3: the first
     request pays the corpus (~20 s at QBE_HEAP_MB=256, MEASURED), every later
     one is a round trip (~20 ms).

THE ONE NAMED RELAXATION (a filed wall, not a fudge): a Platform.program's
driver prints the final MODEL on stdout before it exits 0
(osier-compiler/runtime-roots.mid, the program arm), so after the `exit`
notification the stream carries the model print — `""` + newline — and nothing
else.  The gate asserts exactly those three bytes and prints them as the F-item;
any other byte outside a frame fails.
"""

import json
import os
import select
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))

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
        # A PIPE WRITE CAN BE PARTIAL (buflen 0 => one raw write call), and a
        # short write would make the server see a TRUNCATED burst — the S3
        # coalescing arm sends ~46 KB.  Loop until every byte is in.
        view = memoryview(data)
        while view:
            n = os.write(self.p.stdin.fileno(), view)
            view = view[n:]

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

    def read_frame(self, timeout=120):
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

    def finish(self, timeout=30):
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
    """What the mock peer must say about `text` (mock-check-session.sh's format)."""
    import hashlib
    b = text.encode("utf-8")
    return [{
        "range": {"start": {"line": 0, "character": 0},
                  "end": {"line": 0, "character": 0}},
        "severity": 1,
        "source": "osier",
        "message": "mock %d bytes sha256 %s" % (len(b), hashlib.sha256(b).hexdigest()),
    }]


def expect_diagnostics(peer, uri, text, what):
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


def fixture(name):
    with open(os.path.join(HERE, "fixtures", name), encoding="utf-8") as fh:
        return fh.read()


def alive(pid):
    try:
        os.kill(pid, 0)
    except OSError:
        return False
    return True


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


class Arms:
    """A named arm list; each arm prints PASS/FAIL with its own wall time."""

    def __init__(self, title):
        self.title = title
        self.items = []

    def arm(self, name):
        def deco(fn):
            self.items.append((name, fn))
            return fn
        return deco

    def run(self):
        print("== %s" % self.title)
        failed = 0
        t0 = time.time()
        for name, fn in self.items:
            t = time.time()
            try:
                fn()
                print("  PASS %-68s %8.1f ms" % (name, (time.time() - t) * 1000))
            except Fail as exc:
                failed += 1
                print("  FAIL %-68s %s" % (name, exc))
            except Exception as exc:  # a broken pipe etc. is a failure, not a crash
                failed += 1
                print("  FAIL %-68s %s: %s" % (name, type(exc).__name__, exc))
        print("  -- %d arms, %d failed, %.1f ms wall" % (len(self.items), failed, (time.time() - t0) * 1000))
        print("")
        return failed


# ------------------------------------------------------- session A: the mock

def run_mock(server, mock):
    work = tempfile.mkdtemp(prefix="lsp-smoke-mock-")
    count = os.path.join(work, "count")
    pidfile = os.path.join(work, "child.pid")
    with open(count, "w") as fh:
        fh.write("0")

    env = dict(os.environ)
    env["OSIER_LSP_MOCK"] = mock
    env["OSIER_LSP_MOCK_COUNT"] = count
    env["OSIER_LSP_MOCK_PID"] = pidfile
    env["AOTRUN_ARGV"] = "1"
    env.pop("OSIER_LSP_PER_REQUEST", None)

    arms = Arms("A. the mock session (framing + coalescing + child exit)")
    peer = Peer([server], env)
    state = {"t0": time.time()}

    def qcount():
        with open(count) as fh:
            return int(fh.read().strip() or "0")

    @arms.arm("initialize -> capabilities (id echoed verbatim)")
    def _init():
        peer.send({"jsonrpc": "2.0", "id": 1, "method": "initialize",
                   "params": {"processId": None, "rootUri": None, "capabilities": {}}})
        r = peer.read_frame()
        if r.get("jsonrpc") != "2.0" or r.get("id") != 1:
            raise Fail("bad envelope: %r" % r)
        caps = (r.get("result") or {}).get("capabilities") or {}
        if caps.get("textDocumentSync") != 1:
            raise Fail("textDocumentSync != 1 (full sync): %r" % caps)

    @arms.arm("the peer was SPAWNED at boot (before initialize, one session)")
    def _spawned():
        for _ in range(50):
            if os.path.exists(pidfile) and open(pidfile).read().strip():
                return
            time.sleep(0.02)
        raise Fail("the check peer was not spawned at boot (no %s)" % pidfile)

    @arms.arm("initialized notification -> silence")
    def _initialized():
        peer.send({"jsonrpc": "2.0", "method": "initialized", "params": {}})

    @arms.arm("didOpen -> publishDiagnostics carrying the peer's line (1 Q)")
    def _didopen():
        text = fixture("good.elm")
        uri = "file:///tmp/osier-lsp-smoke/good.elm"
        before = qcount()
        peer.send({"jsonrpc": "2.0", "method": "textDocument/didOpen",
                   "params": {"textDocument": {"uri": uri, "languageId": "elm",
                                               "version": 1, "text": text}}})
        expect_diagnostics(peer, uri, text, "didOpen")
        if qcount() != before + 1:
            raise Fail("didOpen cost %d Q's, expected 1" % (qcount() - before))

    @arms.arm("didChange (full text) -> the NEW text reaches the peer")
    def _didchange():
        text = fixture("bad-type.elm")
        uri = "file:///tmp/osier-lsp-smoke/good.elm"
        peer.send({"jsonrpc": "2.0", "method": "textDocument/didChange",
                   "params": {"textDocument": {"uri": uri, "version": 2},
                              "contentChanges": [{"text": text}]}})
        expect_diagnostics(peer, uri, text, "didChange")

    @arms.arm("didClose -> EMPTY diagnostics for that uri (no Q)")
    def _didclose():
        uri = "file:///tmp/osier-lsp-smoke/good.elm"
        before = qcount()
        peer.send({"jsonrpc": "2.0", "method": "textDocument/didClose",
                   "params": {"textDocument": {"uri": uri}}})
        note = peer.read_frame()
        if (note.get("params") or {}).get("uri") != uri:
            raise Fail("didClose uri mismatch: %r" % note)
        if (note.get("params") or {}).get("diagnostics") != []:
            raise Fail("didClose published non-empty diagnostics: %r" % note)
        if qcount() != before:
            raise Fail("didClose sent a Q (it must be a no-op)")

    @arms.arm("200 didChange in ONE write -> EXACTLY ONE Q (coalescing)")
    def _burst():
        text = "\n".join("v%d = %d" % (i, i) for i in range(60)) + "\n"
        uri = "file:///tmp/osier-lsp-smoke/burst.elm"
        peer.send({"jsonrpc": "2.0", "method": "textDocument/didOpen",
                   "params": {"textDocument": {"uri": uri, "languageId": "elm",
                                               "version": 1, "text": text}}})
        expect_diagnostics(peer, uri, text, "burst/before")
        before = qcount()
        blob = b""
        last = text
        for i in range(200):
            last = text + "-- %d\n" % i
            body = json.dumps({"jsonrpc": "2.0", "method": "textDocument/didChange",
                               "params": {"textDocument": {"uri": uri, "version": 10 + i},
                                          "contentChanges": [{"text": last}]}}).encode()
            blob += b"Content-Length: %d\r\n\r\n" % len(body) + body
        peer.send_raw(blob)
        expect_diagnostics(peer, uri, last, "burst/answer")
        spent = qcount() - before
        if spent != 1:
            raise Fail("a 200-didChange burst spent %d Q's, expected 1" % spent)
        print("    a 200-didChange burst = 1 Q, carrying the LAST text (%d bytes)" % len(last))

    @arms.arm("70 KB document (UTF-8, quotes, backslashes, a literal \"text\":\"uri\" inside)")
    def _big():
        text = big_document()
        uri = "file:///tmp/osier-lsp-smoke/big.elm"
        peer.send({"jsonrpc": "2.0", "method": "textDocument/didOpen",
                   "params": {"textDocument": {"uri": uri, "languageId": "elm",
                                               "version": 1, "text": text}}})
        expect_diagnostics(peer, uri, text, "70KB")

    @arms.arm("multi-byte UTF-8: raw and \\uXXXX escapes reach the peer as the SAME bytes")
    def _escapes():
        text = 'a é 中 😀 "q" \\ \t\nend\n'
        uri = "file:///tmp/osier-lsp-smoke/é中😀.elm"
        for ensure_ascii in (False, True):
            peer.send({"jsonrpc": "2.0", "method": "textDocument/didChange",
                       "params": {"textDocument": {"uri": uri, "version": 3},
                                  "contentChanges": [{"text": text}]}},
                      ensure_ascii=ensure_ascii)
            expect_diagnostics(peer, uri, text, "escapes(ensure_ascii=%s)" % ensure_ascii)

    @arms.arm("pretty-printed body (newlines inside the frame) -> same document")
    def _pretty():
        text = "module Pretty exposing (x)\n\nx =\n    1\n"
        uri = "file:///tmp/osier-lsp-smoke/pretty.elm"
        peer.send({"jsonrpc": "2.0", "method": "textDocument/didOpen",
                   "params": {"textDocument": {"uri": uri, "languageId": "elm",
                                               "version": 1, "text": text}}},
                  indent=2)
        expect_diagnostics(peer, uri, text, "pretty")

    @arms.arm("frame dribbled ONE BYTE AT A TIME")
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

    @arms.arm("TWO frames in ONE write -> two notifications, in order")
    def _coalesced():
        # NOTE: two frames in one write for the SAME uri are now COALESCED when
        # they are didChanges (the S3 behaviour), so this arm uses two different
        # documents: the frames must both be answered, in order, and the first
        # one rides the carry while the second is checked.
        text_a = "module CoalescedA exposing (x)\n\nx =\n    1\n"
        text_b = "module CoalescedB exposing (x)\n\nx =\n    2\n"
        uri_a = "file:///tmp/osier-lsp-smoke/coalesced-a.elm"
        uri_b = "file:///tmp/osier-lsp-smoke/coalesced-b.elm"
        blob = b""
        for uri, text in ((uri_a, text_a), (uri_b, text_b)):
            body = json.dumps({"jsonrpc": "2.0", "method": "textDocument/didOpen",
                               "params": {"textDocument": {"uri": uri, "languageId": "elm",
                                                           "version": 1, "text": text}}}).encode()
            blob += b"Content-Length: %d\r\n\r\n" % len(body) + body
        peer.send_raw(blob)
        expect_diagnostics(peer, uri_a, text_a, "coalesced[0]")
        expect_diagnostics(peer, uri_b, text_b, "coalesced[1]")

    @arms.arm("EMPTY document -> 0 bytes reach the peer (writeFile of \"\")")
    def _empty():
        uri = "file:///tmp/osier-lsp-smoke/empty.elm"
        peer.send({"jsonrpc": "2.0", "method": "textDocument/didOpen",
                   "params": {"textDocument": {"uri": uri, "languageId": "elm",
                                               "version": 1, "text": ""}}})
        expect_diagnostics(peer, uri, "", "empty document")

    @arms.arm("STRING id -> echoed verbatim (quotes and all)")
    def _string_id():
        peer.send({"jsonrpc": "2.0", "id": "abc-1", "method": "initialize",
                   "params": {"capabilities": {}}})
        r = peer.read_frame()
        if r.get("id") != "abc-1":
            raise Fail("string id not echoed verbatim: %r" % r)

    @arms.arm("5 sequential didChange -> 5 Q's (no over-coalescing)")
    def _repeat():
        text = "\n".join("v%d = %d" % (i, i) for i in range(400)) + "\n"
        uri = "file:///tmp/osier-lsp-smoke/repeat.elm"
        before = qcount()
        t0 = time.time()
        for i in range(5):
            peer.send({"jsonrpc": "2.0", "method": "textDocument/didChange",
                       "params": {"textDocument": {"uri": uri, "version": 10 + i},
                                  "contentChanges": [{"text": text}]}})
            expect_diagnostics(peer, uri, text, "repeat[%d]" % i)
        per = (time.time() - t0) * 1000 / 5
        spent = qcount() - before
        if spent != 5:
            raise Fail("5 sequential changes spent %d Q's, expected 5" % spent)
        print("    5 sequential requests, %.1f ms per request (one ask + one temp write)" % per)

    @arms.arm("unknown REQUEST -> -32601 MethodNotFound with the id")
    def _unknown():
        peer.send({"jsonrpc": "2.0", "id": 7, "method": "textDocument/hover",
                   "params": {}})
        r = peer.read_frame()
        if r.get("id") != 7 or (r.get("error") or {}).get("code") != -32601:
            raise Fail("expected -32601 for id 7, got %r" % r)

    @arms.arm("shutdown -> result null")
    def _shutdown():
        peer.send({"jsonrpc": "2.0", "id": 2, "method": "shutdown"})
        r = peer.read_frame()
        if r.get("id") != 2 or "result" not in r or r["result"] is not None:
            raise Fail("bad shutdown response: %r" % r)

    @arms.arm("exit -> clean exit 0; only the model print outside frames")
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

    @arms.arm("shutdown -> the SPAWNED CHILD is gone within 1 s (clean exit)")
    def _child_gone():
        with open(pidfile) as fh:
            child = int(fh.read().strip())
        deadline = time.time() + 1.0
        while time.time() < deadline:
            if not alive(child):
                return
            time.sleep(0.02)
        raise Fail("the check peer (pid %d) is still alive 1 s after exit" % child)

    failed = arms.run()
    print("  (%d Q's served in session A)" % qcount())
    return failed


# ------------------------------------------------------ session B: the real

def run_real(server, real):
    if not os.access(real, os.X_OK):
        raise SystemExit("lsp-smoke: no executable session peer at %s" % real)
    if not os.access(os.path.join(HERE, "out", "LspServer"), os.X_OK):
        raise SystemExit("lsp-smoke: no check server at tools/lsp/out/LspServer "
                         "(build it: bash tools/lsp/build-check.sh)")

    env = dict(os.environ)
    env["OSIER_LSP_MOCK"] = real
    env["AOTRUN_ARGV"] = "1"
    env.pop("OSIER_LSP_PER_REQUEST", None)

    arms = Arms("B. the REAL session (the compiler's check server, spawned once)")
    peer = Peer([server], env)
    cold = {"t": None}

    def diag_of(note, what):
        if note.get("method") != "textDocument/publishDiagnostics":
            raise Fail("%s: expected publishDiagnostics, got %r" % (what, note))
        return (note.get("params") or {}).get("diagnostics")

    @arms.arm("initialize -> capabilities (answered AT ONCE: the child loads in parallel)")
    def _init():
        t = time.time()
        peer.send({"jsonrpc": "2.0", "id": 1, "method": "initialize",
                   "params": {"processId": None, "rootUri": None, "capabilities": {}}})
        r = peer.read_frame()
        caps = (r.get("result") or {}).get("capabilities") or {}
        if caps.get("positionEncoding") != "utf-16":
            raise Fail("positionEncoding is not utf-16: %r" % caps)
        d = time.time() - t
        if d > 5.0:
            raise Fail("initialize waited %.1f s — it must not wait for the corpus" % d)
        cold["init"] = d

    @arms.arm("didOpen(emoji-col.elm) -> character 12 (UTF-16 units, END TO END)")
    def _emoji():
        text = fixture("emoji-col.elm")
        uri = "file:///tmp/osier-lsp-smoke/emoji-col.elm"
        t = time.time()
        peer.send({"jsonrpc": "2.0", "method": "textDocument/didOpen",
                   "params": {"textDocument": {"uri": uri, "languageId": "elm",
                                               "version": 1, "text": text}}})
        ds = diag_of(peer.read_frame(), "emoji")
        cold["first"] = time.time() - t
        if len(ds) != 1:
            raise Fail("expected exactly one diagnostic, got %d: %r" % (len(ds), ds))
        d = ds[0]
        ch = d["range"]["start"]["character"]
        line = d["range"]["start"]["line"]
        # The identifier starts after `    "😀" ++ ` = 11 code points = 12 UTF-16
        # units on the 0-based line 12; a BYTE column would be 14 and a
        # code-point column 11 (w739's three measurements).
        if line != 12 or ch != 12:
            raise Fail("expected the squiggle at line 12 character 12 (UTF-16 units); got %r:%r and message %r"
                       % (line, ch, d.get("message", "")[:120]))
        if "undefinedAfterEmoji" not in d.get("message", ""):
            raise Fail("the diagnostic does not name the identifier: %r" % d.get("message", "")[:120])
        print("    emoji-col.elm: line %d character %d (1 emoji = 2 UTF-16 units), message %r"
              % (line, ch, d["message"][:60]))

    @arms.arm("didChange(good text) -> EMPTY diagnostics (the same session answers)")
    def _good():
        text = fixture("good.elm")
        uri = "file:///tmp/osier-lsp-smoke/emoji-col.elm"
        peer.send({"jsonrpc": "2.0", "method": "textDocument/didChange",
                   "params": {"textDocument": {"uri": uri, "version": 2},
                              "contentChanges": [{"text": text}]}})
        ds = diag_of(peer.read_frame(), "good")
        if ds != []:
            raise Fail("expected no diagnostics for good.elm, got %r" % ds)

    @arms.arm("didChange(bad-type) x3 -> each answered, warm per-request wall")
    def _warm():
        text = fixture("bad-type.elm")
        uri = "file:///tmp/osier-lsp-smoke/warm.elm"
        walls = []
        for v in range(3):
            t = time.time()
            peer.send({"jsonrpc": "2.0", "method": "textDocument/didChange",
                       "params": {"textDocument": {"uri": uri, "version": 3 + v},
                                  "contentChanges": [{"text": text}]}})
            ds = diag_of(peer.read_frame(), "warm[%d]" % v)
            walls.append((time.time() - t) * 1000)
            if not ds:
                raise Fail("expected a diagnostic for bad-type.elm, got %r" % ds)
        print("    warm per-request wall: %s ms (a request is parse+infer, not a process)"
              % ", ".join("%.1f" % w for w in walls))

    @arms.arm("200 didChange in ONE write -> one answer (coalesced, latest text)")
    def _burst_real():
        text = fixture("bad-type.elm")
        uri = "file:///tmp/osier-lsp-smoke/warm.elm"
        blob = b""
        for i in range(200):
            body = json.dumps({"jsonrpc": "2.0", "method": "textDocument/didChange",
                               "params": {"textDocument": {"uri": uri, "version": 100 + i},
                                          "contentChanges": [{"text": text}]}}).encode()
            blob += b"Content-Length: %d\r\n\r\n" % len(body) + body
        t = time.time()
        peer.send_raw(blob)
        ds = diag_of(peer.read_frame(), "burst-real")
        wall = (time.time() - t) * 1000
        if not ds:
            raise Fail("expected a diagnostic for the coalesced burst, got %r" % ds)
        print("    a 200-didChange burst against the real server: ONE answer in %.1f ms" % wall)

    @arms.arm("didClose -> EMPTY diagnostics (no round trip to the peer)")
    def _close():
        uri = "file:///tmp/osier-lsp-smoke/warm.elm"
        peer.send({"jsonrpc": "2.0", "method": "textDocument/didClose",
                   "params": {"textDocument": {"uri": uri}}})
        ds = diag_of(peer.read_frame(), "close")
        if ds != []:
            raise Fail("didClose published non-empty diagnostics: %r" % ds)

    @arms.arm("shutdown -> null, exit -> rc 0, only the model print outside frames")
    def _exit():
        peer.send({"jsonrpc": "2.0", "id": 2, "method": "shutdown"})
        r = peer.read_frame()
        if r.get("id") != 2 or "result" not in r or r["result"] is not None:
            raise Fail("bad shutdown response: %r" % r)
        peer.send({"jsonrpc": "2.0", "method": "exit"})
        rc, rest, err = peer.finish()
        if rc != 0:
            raise Fail("exit code %r (stderr %r)" % (rc, err[-400:]))
        if rest not in (MODEL_PRINT, b""):
            raise Fail("bytes outside a frame after exit: %r" % rest)

    failed = arms.run()
    if cold.get("first") is not None:
        print("  COLD START (initialize answered in %.1f ms; the FIRST CHECK waited %.1f s"
              " for the child's one-off corpus load; every later request is a round trip plus"
              " parse+infer)" % (cold.get("init", 0.0) * 1000, cold["first"]))
    return failed


# ------------------------------------- session C: the per-request A/B (cheap)

def run_per_request(server, mock):
    """The landed S1 path, OSIER_LSP_PER_REQUEST=1, against the PER-REQUEST mock
    peer (tools/lsp/mock-check.sh — it takes the document path as argv[1], the
    session mock would sit on the client's own stdin): the mechanism still
    works, and its per-request wall is what S3 removes.  Cheap on purpose — the
    real peer's fallback cost is the corpus check per request (~39 s, MEASURED
    by parity.py --oneshot)."""
    env = dict(os.environ)
    env["OSIER_LSP_MOCK"] = os.path.join(HERE, "mock-check.sh")
    env["OSIER_LSP_PER_REQUEST"] = "1"
    env["AOTRUN_ARGV"] = "1"

    arms = Arms("C. the FALLBACK (OSIER_LSP_PER_REQUEST=1, one exec per request)")
    peer = Peer([server], env)

    @arms.arm("initialize + didOpen + didChange -> the SAME answers, one exec each")
    def _fallback():
        peer.send({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {}})
        peer.read_frame()
        uri = "file:///tmp/osier-lsp-smoke/fallback.elm"
        t = time.time()
        for v, text in ((1, fixture("good.elm")), (2, fixture("bad-type.elm"))):
            if v == 1:
                peer.send({"jsonrpc": "2.0", "method": "textDocument/didOpen",
                           "params": {"textDocument": {"uri": uri, "languageId": "elm",
                                                       "version": v, "text": text}}})
            else:
                peer.send({"jsonrpc": "2.0", "method": "textDocument/didChange",
                           "params": {"textDocument": {"uri": uri, "version": v},
                                      "contentChanges": [{"text": text}]}})
            expect_diagnostics(peer, uri, text, "fallback[%d]" % v)
        print("    per-request wall (mock peer, one exec each): %.1f ms/request"
              % ((time.time() - t) * 1000 / 2))

    @arms.arm("exit -> rc 0")
    def _exit():
        peer.send({"jsonrpc": "2.0", "method": "exit"})
        rc, rest, err = peer.finish()
        if rc != 0:
            raise Fail("exit code %r (stderr %r)" % (rc, err[-400:]))

    return arms.run()


def main(argv):
    server = os.path.join(HERE, "osier-lsp")
    mock = os.path.join(HERE, "mock-check-session.sh")
    real = os.path.join(HERE, "check-session")
    only = None
    i = 1
    while i < len(argv):
        if argv[i] == "--server":
            server = os.path.abspath(argv[i + 1]); i += 2
        elif argv[i] == "--check":
            mock = os.path.abspath(argv[i + 1]); i += 2
        elif argv[i] == "--real":
            real = os.path.abspath(argv[i + 1]); i += 2
        elif argv[i] == "--only":
            only = argv[i + 1]; i += 2
        else:
            sys.stderr.write("usage: lsp-smoke.py [--server PATH] [--check MOCK] "
                             "[--real SESSION] [--only a|b|c]\n")
            return 2
    if not os.access(server, os.X_OK):
        sys.stderr.write("lsp-smoke: no executable server at %s\n" % server)
        return 2
    if not os.access(mock, os.X_OK):
        sys.stderr.write("lsp-smoke: no executable check peer at %s\n" % mock)
        return 2

    failed = 0
    if only in (None, "a"):
        failed += run_mock(server, mock)
    if only in (None, "c"):
        failed += run_per_request(server, mock)
    if only in (None, "b"):
        failed += run_real(server, real)
    print("lsp-smoke: %d failed arm(s)" % failed)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
