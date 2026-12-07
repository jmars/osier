#!/usr/bin/env python3
"""parity.py -- the LSP check server's PARITY ORACLE (handoff-osier-lsp-plan S2).

The check server must report the COMPILER'S OWN diagnostics, not a second
opinion. This runner proves that: for a pinned fixture set it asks `run.js` (the
compiler's own pipeline) for its verdict and asks the server for its
publishDiagnostics line, and diffs the two.

  run.js verdict                       server must answer
  ----------------------------------   ------------------------------------------
  `err parse error at row R column C: <m>`   the FIRST diagnostic at (R,C) with message <m>
  `err type error at R:C: <m>`               exactly ONE diagnostic at (R,C) with message <m>
  anything else (the front end ACCEPTED)     an EMPTY diagnostics array

THE SERVER'S ANSWER IS A BARE JSON ARRAY (the diagnostics that belong inside
textDocument/publishDiagnostics): the landed S1 front end splices the peer's
stdout into that notification verbatim (tools/lsp/Lsp.elm's `checkRun`), so the
array carries no file of its own -- the notification's uri is the front end's.

THE THIRD ROW IS A CLAIM, NOT A GAP: `run.js` refuses a group at several tiers,
and most of them are BELOW the Elm front end (Mid.Module's duplicate-definition
check, Lower/Resolve's import ambiguity and shadowing, Mid.FromAst's integer
range, QBE lowering). The server's pipeline is `Elm.Parser.parseToFile` ->
`Type.Infer.inferUnit` -> `Type.Check.checkBuiltins` (the brief's trio), so a
source those tiers refuse after the front end accepts it must get NO
diagnostic -- and the third row is what pins exactly that.

POSITIONS ARE COMPARED IN LSP'S OWN UNITS: `line` is checked against run.js's
1-based row (minus one), and `character` against the UTF-16 code-unit offset
computed from the FIXTURE FILE by `expected_character` — not by adding one back
to both sides. That distinction is not pedantry: adding one back compares the
server against run.js in whatever unit the server happens to emit, which is how
a server reporting BYTE columns stayed green across 13 fixtures. run.js counts
code points, LSP counts UTF-16 code units, and this runner knows both, so the
oracle does not share the server's code. Messages are compared byte for byte
after stripping one trailing newline from `run.js`'s file payload (`err ` is
followed by `Type.Error.render`'s text).

ONE server process serves the whole set (that is the long-lived session the
unit exists to exercise): the launch-to-first-response wall is the COLD START,
and the per-request wall is reported. Nothing here is a gate row: the runner is
a tools/ script (the registry is run-elm-gate.sh's owner's call).

`--stress N` runs the SAME server as a long session instead: N requests round
robin over the fixture set, no run.js, with whatever GC knobs the caller's
environment carries (QBE_MIDGC_STATS=1 / QBE_MIDGC_VERIFY=1) -- the unit's
long-lived-heap measurement. It reports the cold start, the per-request
min/median/p90/max, the FIRST HUNDRED against the LAST HUNDRED (a request whose
cost grows with the request count is retention, not work), and the server's
stderr (where the collector's stats and any verifier die go).

Usage:
  python3 tools/lsp/parity.py [--server PATH] [--root DIR] [--fixture PATH ...]
                              [--verbose]
  python3 tools/lsp/parity.py --stress 1000
  python3 tools/lsp/parity.py --oneshot

`--oneshot` exercises the OTHER way in, the one S1 actually calls: for the first
`--oneshot-limit` fixtures (default 3) it runs tools/lsp/check-server -- the
per-request launcher -- exactly as the front end does (`<launcher> <path>`) and
requires ONE line of stdout that is a JSON array agreeing with run.js. That mode
pays the corpus check per invocation (~40 s each, MEASURED), which is the reason
the default is 3 and not the whole set.

Exit: 0 every fixture agreed / every stress request answered; 1 a disagreement,
a silent die or a non-zero server exit; 2 a tooling problem.
"""

import argparse
import json
import os
import re
import subprocess
import sys
import tempfile
import time

ROOT_DEFAULT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

FIXTURES = [
    # the parser's own refusal (the integer-literal out-of-range message)
    "tests/elm-fixtures/inttoobigparse.elm",
    # the desugar's refusal, positioned at the construct the user wrote
    "tests/elm-fixtures/letstar_nobind.elm",
    # ordinary type errors, spread across the checker's families
    "tests/elm-fixtures/tyerr_numstr.elm",
    "tests/elm-fixtures/tyerr_arity.elm",
    "tests/elm-fixtures/tyerr_update_missing_field.elm",
    "tests/elm-fixtures/rowgadt_escape.elm",
    "tests/elm-fixtures/a2b_fieldshape.elm",
    "tests/elm-fixtures/hkt_arity.elm",
    "tests/elm-fixtures/gadtrec.elm",
    "tests/elm-fixtures/refutneg.elm",
    # sources the front end ACCEPTS (the strings/float fixtures the plan names)
    "tests/elm-fixtures/strings.elm",
    "tests/elm-fixtures/floatarith.elm",
    "tests/elm-fixtures/a2b_fieldpos.elm",
    # THE UTF-16 FALSIFIER (review w737's Q4): an astral char before the error,
    # so the advertised positionEncoding:"utf-16" is checked against an editor's
    # own count rather than against run.js (which counts code points and cannot
    # see the difference).
    "tools/lsp/fixtures/emoji-col.elm",
]

PARSE_PREFIX = re.compile(r"^parse error at row (\d+) column (\d+): (.*)$", re.S)
TYPE_PREFIX = re.compile(r"^type error at (\d+):(\d+): (.*)$", re.S)


def module_entry(path):
    """`<Mod>.main` from the fixture's own module line -- an entry that exists
    keeps run.js's lowering stage honest for the ACCEPTED fixtures."""
    with open(path, encoding="utf-8", errors="surrogateescape") as handle:
        head = handle.readline()
    match = re.match(r"module\s+([A-Za-z0-9_.]+)", head)
    return (match.group(1) if match else "Module") + ".main"


def run_js_verdict(root, fixture, workdir, index):
    """run.js's own verdict for ONE source, read out of the .ssa it writes."""
    out = os.path.join(workdir, "parity-%d.ssa" % index)
    env = dict(os.environ)
    env["QBE"] = "1"
    env["QBE_ENTRY"] = module_entry(fixture)
    started = time.time()
    proc = subprocess.run(
        ["node", os.path.join(root, "osier-compiler", "run.js"), fixture, out],
        cwd=os.path.join(root, "osier-compiler"),
        env=env,
        stdin=subprocess.DEVNULL,
        capture_output=True,
        text=True,
    )
    wall = time.time() - started
    if not os.path.exists(out):
        return {"kind": "tooling", "detail": proc.stderr[-400:] or "no .ssa", "wall": wall}
    with open(out, encoding="utf-8", errors="surrogateescape") as handle:
        text = handle.read()
    if not text.startswith("err "):
        return {"kind": "accepted", "detail": "run.js compiled it", "wall": wall}
    payload = text[4:].rstrip()
    match = PARSE_PREFIX.match(payload)
    if match:
        return {
            "kind": "parse",
            "row": int(match.group(1)),
            "col": int(match.group(2)),
            "message": match.group(3).rstrip(),
            "wall": wall,
        }
    match = TYPE_PREFIX.match(payload)
    if match:
        return {
            "kind": "type",
            "row": int(match.group(1)),
            "col": int(match.group(2)),
            "message": match.group(3).rstrip(),
            "wall": wall,
        }
    return {"kind": "accepted", "detail": "refused below the front end: " + payload.split("\n")[0][:90], "wall": wall}


def utf16_units(text):
    """The UTF-16 code-unit length of `text` — what an editor counts."""
    return sum(2 if ord(ch) > 0xFFFF else 1 for ch in text)


def expected_character(fixture, row, col):
    """run.js's 1-based CODE-POINT column -> the 0-based UTF-16 unit LSP means.

    run.js's column counts code points, so the prefix it points past is
    `col - 1` code points long; the character an editor needs is that prefix
    measured in UTF-16 units. The two agree for ASCII and differ by one per
    astral char before the position -- which is exactly the falsifier.
    """
    with open(fixture, encoding="utf-8") as handle:
        lines = handle.read().split("\n")
    if row - 1 >= len(lines):
        return None
    prefix = lines[row - 1][: col - 1]
    if len(prefix) != col - 1:
        return None  # the column points past the row: nothing to convert
    return utf16_units(prefix)


def compare(verdict, diagnostics, fixture=None):
    """The server's diagnostics against run.js's verdict: a list of disagreements."""
    problems = []
    if not isinstance(diagnostics, list):
        return ["the answer is not a JSON array: %r" % (diagnostics,)]
    if len(diagnostics) == 1 and str(diagnostics[0].get("message", "")).startswith("check server: "):
        problems.append("the server could not answer: %s" % diagnostics[0]["message"])
    if verdict["kind"] == "accepted":
        if diagnostics:
            problems.append("run.js's front end ACCEPTED (%s) but the server reported %d diagnostic(s): %s"
                            % (verdict["detail"], len(diagnostics), json.dumps(diagnostics[:2])))
        return problems
    if not diagnostics:
        problems.append("run.js refused (%s at %d:%d) but the server reported none"
                        % (verdict["kind"], verdict["row"], verdict["col"]))
        return problems
    first = diagnostics[0]
    line = first["range"]["start"]["line"] + 1
    character = first["range"]["start"]["character"] + 1
    if line != verdict["row"]:
        problems.append("line: run.js says %d, server says %d" % (verdict["row"], line))
    # THE CHARACTER IS COMPARED IN LSP'S OWN UNIT, not by adding one back to
    # both sides: adding one back makes the server and run.js agree in whatever
    # unit the server happens to emit, which is how the code-point/UTF-16 defect
    # stayed green across 13 fixtures.
    expected = expected_character(fixture, verdict["row"], verdict["col"]) if fixture else None
    if expected is None:
        if character != verdict["col"]:
            problems.append("position: run.js says %d:%d, server says %d:%d"
                            % (verdict["row"], verdict["col"], line, character))
    elif first["range"]["start"]["character"] != expected:
        problems.append("character: UTF-16 unit %d expected at line %d (run.js's code-point column %d), server says %d"
                        % (expected, verdict["row"] - 1, verdict["col"], first["range"]["start"]["character"]))
    if first["message"].rstrip() != verdict["message"]:
        problems.append("message: run.js %r, server %r"
                        % (verdict["message"], first["message"].rstrip()))
    if verdict["kind"] == "type" and len(diagnostics) != 1:
        problems.append("count: a type error is one diagnostic, the server reported %d" % len(diagnostics))
    return problems


def start_server(root, server, entry, workdir):
    started = time.time()
    env = dict(os.environ)
    # The native artifact is driven BY NAME: argv[1] is the entry key, and
    # AOTRUN_ARGV=1 is what makes Rt.main hand the process arguments over as
    # strings instead of parsing each as an int|float (runtime-8.mid's
    # parseArg; without it the driver refuses with its usage line).
    env["AOTRUN_ARGV"] = "1"
    # STDERR GOES TO A FILE, NOT A PIPE: QBE_MIDGC_STATS=1 makes the runtime
    # write its stats to stderr AS THE SESSION RUNS, and a pipe nobody drains
    # fills (64 KiB) and blocks the SERVER mid-write -- MEASURED: 1000 requests
    # deadlocked with both processes idle after 25 minutes, 0:00 CPU.
    stderr_path = os.path.join(workdir, "lsp-server.stderr")
    stderr_file = open(stderr_path, "w", encoding="utf-8", errors="surrogateescape")
    proc = subprocess.Popen(
        [server, entry],
        cwd=root,
        env=env,
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=stderr_file,
        text=True,
        bufsize=1,
    )
    return proc, started, stderr_path


def read_stderr(stderr_path):
    with open(stderr_path, encoding="utf-8", errors="surrogateescape") as handle:
        return handle.read()


def ask(proc, path):
    """One request round trip: write `Q<path>`, read one line, time it."""
    requested = time.time()
    proc.stdin.write("Q" + path + "\n")
    proc.stdin.flush()
    line = proc.stdout.readline()
    return line, time.time() - requested


def percentile(sorted_walls, fraction):
    index = int(len(sorted_walls) * fraction)
    return sorted_walls[min(index, len(sorted_walls) - 1)]


def stress(root, server, entry, fixtures, count, workdir):
    """The long-session measurement: `count` requests, one server process."""
    proc, started, stderr_path = start_server(root, server, entry, workdir)
    walls = []
    cold = None
    failures = 0
    for index in range(count):
        fixture = fixtures[index % len(fixtures)]
        line, wall = ask(proc, fixture)
        if cold is None:
            cold = time.time() - started
        if not line:
            print("stress: the server closed stdout at request %d" % index, file=sys.stderr)
            proc.kill()
            return 2
        walls.append(wall)
        try:
            answer = json.loads(line)
        except json.JSONDecodeError:
            failures += 1
            print("stress: request %d answered a non-JSON line: %r" % (index, line[:120]), file=sys.stderr)
            continue
        if not isinstance(answer, list):
            failures += 1
            print("stress: request %d answered a non-array: %r" % (index, answer), file=sys.stderr)
        elif len(answer) == 1 and str(answer[0].get("message", "")).startswith("check server: "):
            failures += 1
            print("stress: request %d could not be answered: %s" % (index, answer[0]["message"]), file=sys.stderr)
    proc.stdin.close()
    tail = proc.stdout.read()
    proc.wait(timeout=300)
    stderr = read_stderr(stderr_path)

    ordered = sorted(walls)
    head = sum(walls[:100]) / max(1, min(100, len(walls)))
    tail_mean = sum(walls[-100:]) / max(1, min(100, len(walls)))
    print()
    print("stress: %d requests, %d failure(s), server rc %d" % (count, failures, proc.returncode))
    print("stress: cold start (launch -> first response) %.0f ms" % ((cold or 0) * 1000))
    print("stress: per request min %.2f ms  median %.2f ms  p90 %.2f ms  max %.2f ms"
          % (ordered[0] * 1000, percentile(ordered, 0.5) * 1000,
             percentile(ordered, 0.9) * 1000, ordered[-1] * 1000))
    print("stress: first 100 mean %.2f ms, last 100 mean %.2f ms (drift %+.1f%%)"
          % (head * 1000, tail_mean * 1000, (tail_mean / head - 1) * 100 if head else 0))
    if tail.strip():
        print("stress: after the last request the driver printed its final model (%r) -- the plan's F4"
              % tail.strip()[:80])
    if stderr.strip():
        lines = stderr.strip().split("\n")
        print("stress: server stderr, %d line(s), last 24:" % len(lines))
        for line in lines[-24:]:
            print("   | " + line)
    for marker in ("qbe-rt:", "verify", "out of memory", "non-exhaustive"):
        if marker in stderr:
            print("stress: FAIL -- the server's stderr names %r" % marker)
            failures += 1
    if proc.returncode != 0:
        print("stress: FAIL -- the server exited %d (a clean end of stream is a 0)" % proc.returncode)
        failures += 1
    return 0 if failures == 0 else 1


def oneshot(root, launcher, fixtures, limit, workdir):
    """The S1 handoff, end to end: launcher + document path -> ONE JSON line."""
    verdicts = []
    for index, fixture in enumerate(fixtures[:limit]):
        verdict = run_js_verdict(root, fixture, workdir, index)
        if verdict["kind"] == "tooling":
            print("oneshot: run.js produced no verdict for %s: %s" % (fixture, verdict["detail"]), file=sys.stderr)
            return 2
        verdict["fixture"] = fixture
        verdict["name"] = os.path.relpath(fixture, root)
        verdicts.append(verdict)
    problems_total = 0
    for verdict in verdicts:
        requested = time.time()
        proc = subprocess.run([launcher, verdict["fixture"]], capture_output=True, text=True,
                              stdin=subprocess.DEVNULL)
        wall = time.time() - requested
        out = proc.stdout
        problems = []
        if proc.returncode != 0:
            problems.append("the launcher exited %d; stderr: %r" % (proc.returncode, proc.stderr[-300:]))
        if out.count("\n") != 0:
            problems.append("stdout is not ONE line (a model line survived?): %r" % out[:200])
        try:
            answer = json.loads(out)
        except json.JSONDecodeError as exc:
            problems.append("stdout is not JSON (%s): %r" % (exc, out[:200]))
            answer = None
        if answer is not None:
            problems += compare(verdict, answer, verdict["fixture"])
        problems_total += len(problems)
        label = {"parse": "parse", "type": "type", "accepted": "accept"}[verdict["kind"]]
        print("%-5s %-46s %s  (%.0f ms)" % ("PASS" if not problems else "FAIL", verdict["name"], label, wall * 1000))
        for problem in problems:
            print("      %s" % problem)
    print()
    print("oneshot: %d fixtures through tools/lsp/check-server, %d disagreement(s)"
          % (len(verdicts), problems_total))
    return 0 if problems_total == 0 else 1


def main(argv):
    parser = argparse.ArgumentParser()
    parser.add_argument("--server", default=None, help="the check server binary (default tools/lsp/out/LspServer)")
    parser.add_argument("--root", default=ROOT_DEFAULT, help="repo root (default: the tree this script is in)")
    parser.add_argument("--fixture", action="append", default=None, help="replace the pinned fixture set")
    parser.add_argument("--stress", type=int, default=None, help="N requests in one session, no parity comparison")
    parser.add_argument("--oneshot", action="store_true", help="the S1 handoff: run tools/lsp/check-server per fixture")
    parser.add_argument("--launcher", default=None, help="the per-request launcher (default tools/lsp/check-server)")
    parser.add_argument("--oneshot-limit", type=int, default=3, help="how many fixtures through the launcher (each pays the corpus check)")
    parser.add_argument("--entry", default="LspServer.main", help="the artifact's entry key (argv[1]; default LspServer.main)")
    parser.add_argument("--verbose", action="store_true")
    args = parser.parse_args(argv)

    root = os.path.abspath(args.root)
    server = args.server or os.path.join(root, "tools", "lsp", "out", "LspServer")
    if not os.path.isfile(server):
        print("parity: no server binary at %s (build it: bash tools/lsp/build-check.sh)" % server, file=sys.stderr)
        return 2
    fixtures = [os.path.abspath(f if os.path.isabs(f) else os.path.join(root, f))
                for f in (args.fixture or FIXTURES)]
    for fixture in fixtures:
        if not os.path.isfile(fixture):
            print("parity: no fixture at %s" % fixture, file=sys.stderr)
            return 2

    workdir = tempfile.mkdtemp(prefix="lsp-parity-")

    if args.oneshot:
        launcher = args.launcher or os.path.join(root, "tools", "lsp", "check-server")
        if not os.path.isfile(launcher):
            print("oneshot: no launcher at %s" % launcher, file=sys.stderr)
            return 2
        return oneshot(root, launcher, fixtures, args.oneshot_limit, workdir)

    if args.stress is not None:
        return stress(root, server, args.entry, fixtures, args.stress, workdir)

    verdicts = []
    for index, fixture in enumerate(fixtures):
        verdict = run_js_verdict(root, fixture, workdir, index)
        if verdict["kind"] == "tooling":
            print("parity: run.js produced no verdict for %s: %s" % (fixture, verdict["detail"]), file=sys.stderr)
            return 2
        verdict["fixture"] = fixture
        verdict["name"] = os.path.relpath(fixture, root)
        verdicts.append(verdict)

    server_proc, started, stderr_path = start_server(root, server, args.entry, workdir)
    problems_total = 0
    first_response = None
    for verdict in verdicts:
        line, request_wall = ask(server_proc, verdict["fixture"])
        if first_response is None:
            first_response = time.time() - started
        if not line:
            print("parity: the server closed stdout without answering %s" % verdict["name"], file=sys.stderr)
            server_proc.kill()
            return 2
        try:
            answer = json.loads(line)
        except json.JSONDecodeError as exc:
            print("parity: %s answered a non-JSON line (%s): %r" % (verdict["name"], exc, line[:200]), file=sys.stderr)
            server_proc.kill()
            return 2
        problems = compare(verdict, answer, verdict["fixture"])
        problems_total += len(problems)
        label = {"parse": "parse", "type": "type", "accepted": "accept"}[verdict["kind"]]
        print("%-5s %-46s %s  (%.0f ms)"
              % ("PASS" if not problems else "FAIL", verdict["name"], label, request_wall * 1000))
        if args.verbose and verdict["kind"] != "accepted":
            print("      run.js: %s at %d:%d: %s"
                  % (verdict["kind"], verdict["row"], verdict["col"], verdict["message"].split("\n")[0]))
        for problem in problems:
            print("      %s" % problem)

    server_proc.stdin.close()
    tail = server_proc.stdout.read()
    server_proc.wait(timeout=120)
    stderr = read_stderr(stderr_path)

    print()
    print("parity: %d fixtures, %d disagreement(s), cold start %.0f ms, rc %d"
          % (len(verdicts), problems_total, (first_response or 0) * 1000, server_proc.returncode))
    if tail.strip():
        print("parity: after the last request the driver printed its final model (%r) -- the plan's F4"
              % tail.strip()[:80])
    if stderr.strip():
        print("parity: server stderr: %r" % stderr.strip()[:400])
    if server_proc.returncode != 0:
        print("parity: the server exited %d (a clean end of stream is a 0)" % server_proc.returncode)
        problems_total += 1
    return 0 if problems_total == 0 else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
