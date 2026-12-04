#!/usr/bin/env python3
"""hoist-lint.py — repeated applications of the suite's expensive helpers.

    tools/hoist-lint.py                 # full ranked report
    tools/hoist-lint.py --summary       # the build.sh wiring (top 3 groups)
    tools/hoist-lint.py --min 3 --src osier-compiler/src

WHY IT EXISTS.  Elm has no CSE: a `let` in the test harness's `checks` is the
only way a heavy value is computed once, and the heavy values here are whole
runtime passes (`rtProgram`/`Rt.loadArm`/`QbeLower.lowerWith` = a full parse
and check+lower of the 689 KB runtime AST each).  Nothing in the type system or
the compiler says "this call is expensive and you are about to make it again",
so the repetition is found by reading, or here, by scanning.  REPORT ONLY: the
script rewrites nothing and edits nothing under src/.

WHAT COUNTS AS A FINDING.  Two or more source applications of the same helper
with the same normalised argument text.  The count is the number of SITES, not
the number of dynamic calls — see LIMITS.

TEXT HANDLING.
  * comments are stripped before scanning (`--` to end of line, `{- -}` with
    nesting); a helper named in prose is not a site.  String literals keep
    their contents (they are arguments like any other).
  * a multi-line application is joined: after the helper, atoms (identifiers,
    literals, `(...)`/`[...]`/`{...}` groups with balanced brackets) are taken
    while Elm's layout rule permits — a continuation line must be indented
    deeper than the application's first token — or while the group is open.
  * whitespace runs collapse to one space, so the same call written at two
    indentation levels is one group.
  * `foo.bar` and a bare `bar` group together only for the bare helper names
    below (`spliceArm` and `Rt.spliceArm` are the same function); a dotted
    helper name (`QbeLower.lower`) matches only as written.

LIMITS — say these out loud rather than reading the numbers as dynamic counts.
  * ALIASES: imports that rename a helper, a `let`-bound partial application,
    and an operator section are not followed.  `QbeLower.lowerWith` is matched
    as written; `let lower = QbeLower.lowerWith ... in lower ...` is invisible.
  * INDIRECTION: a helper applied ONCE inside a body that a row family calls
    151 times is one site here (`t8SplicedRow`'s `rtProgram`), because the
    source repeats nothing.  Per-run multiplicity is the plan's number, not
    this one.
  * LAMBDAS: a `\\x -> ...` argument ends the scan — the body is scanned on its
    own when the tokeniser reaches it, but not as part of the outer call.
  * NO TYPE INFO: a local binding that happens to share a helper's name is
    counted (`lower` here is qualified-only, the rest are not).

Zero findings prints one clean line, so this is safe on a build.
"""

import argparse
import os
import re
import sys

# The known-expensive set (verified against the compiler's own definitions:
# each one is a full parse, check+lower, whole-closure lower or print of the
# runtime-sized input).  Extend only where the cost is real.
HELPERS = [
    "rtProgram",
    "rtProgramGc",
    "Rt.loadArm",
    "QbeLower.lowerWith",
    "QbeLower.lower",
    "spliceArm",
    "emitUserSsa",
    "emitUserSsaSeeded",
]

# A bare helper name also matches a qualified use (`Rt.spliceArm`); a dotted
# one matches only as written.
BARE = [h for h in HELPERS if "." not in h]

# Reserved words that cannot begin an argument atom.
KEYWORDS = {
    "of", "then", "else", "in", "let", "case", "if", "type", "module",
    "import", "exposing", "as", "port", "infix", "effect", "where",
}

TOKEN_RE = re.compile(
    r"""
     (?P<ws>[ \t\r\n]+)
    |(?P<str>"(?:\\.|[^"\\])*")
    |(?P<chr>'(?:\\.|[^'\\])+')
    |(?P<num>[0-9][0-9A-Za-z_.]*)
    |(?P<ident>[A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*)*)
    |(?P<open>[(\[{])
    |(?P<close>[)\]},;])
    |(?P<op>[^ \t\r\nA-Za-z0-9_(\[\]{}"]+)
    """,
    re.X,
)

OPEN_OF = {"(": ")", "[": "]", "{": "}"}


def blank(s):
    """Same length, same newlines, no content (so line numbers survive)."""
    return "".join("\n" if c == "\n" else " " for c in s)


def mask(src):
    """src with comments blanked out and string/char literals kept verbatim."""
    out = []
    i, n = 0, len(src)
    while i < n:
        c = src[i]
        if c == '"' or c == "'":
            quote = c
            j = i + 1
            while j < n:
                if src[j] == "\\":
                    j += 2
                    continue
                if src[j] == quote:
                    j += 1
                    break
                j += 1
            out.append(src[i:j])
            i = j
            continue
        if src.startswith("{-", i):
            depth, j = 1, i + 2
            while j < n and depth:
                if src.startswith("{-", j):
                    depth += 1
                    j += 2
                elif src.startswith("-}", j):
                    depth -= 1
                    j += 2
                else:
                    j += 1
            out.append(blank(src[i:j]))
            i = j
            continue
        if src.startswith("--", i):
            j = src.find("\n", i)
            j = n if j < 0 else j
            out.append(blank(src[i:j]))
            i = j
            continue
        out.append(c)
        i += 1
    return "".join(out)


class Tok:
    __slots__ = ("kind", "text", "line", "col", "start", "end")

    def __init__(self, kind, text, line, col, start, end):
        self.kind, self.text, self.line, self.col = kind, text, line, col
        self.start, self.end = start, end


def tokenize(text):
    toks = []
    line, line_start = 1, 0
    for m in TOKEN_RE.finditer(text):
        kind = m.lastgroup
        if kind == "ws":
            chunk = m.group()
            nl = chunk.count("\n")
            if nl:
                line += nl
                line_start = m.start() + chunk.rfind("\n") + 1
            continue
        toks.append(Tok(kind, m.group(), line, m.start() - line_start,
                        m.start(), m.end()))
    return toks


def match_helper(name):
    if name in HELPERS:
        return name
    for h in BARE:
        if name.endswith("." + h):
            return h
    return None


def collapse(text):
    return re.sub(r"\s+", " ", text).strip()


def consume_group(toks, i):
    """toks[i] is an opening bracket; return (index past its close, end token)."""
    depth = 0
    j = i
    while j < len(toks):
        t = toks[j]
        if t.kind == "open":
            depth += 1
        elif t.kind == "close":
            # `)`/`]`/`}` close; `,`/`;` inside a group are handled by depth
            if t.text in OPEN_OF.values():
                depth -= 1
                if depth == 0:
                    return j + 1, toks[j]
        j += 1
    return j, toks[-1]


def consume_args(masked, toks, i):
    """The argument atoms of the application starting at toks[i].

    Elm's layout rule bounds the scan: an atom on a later line joins only if it
    is indented deeper than the helper token.  Returns (atoms, next index).
    """
    col0 = toks[i].col
    last_line = toks[i].line
    args = []
    j = i + 1
    while j < len(toks):
        t = toks[j]
        if t.kind == "open":
            deeper = t.line == last_line or t.col > col0
            if not deeper:
                break
            end, end_tok = consume_group(toks, j)
            args.append(collapse(masked[t.start:end_tok.end]))
            last_line = end_tok.line
            j = end
            continue
        if t.kind in ("str", "chr", "num"):
            pass
        elif t.kind == "ident" and t.text not in KEYWORDS:
            pass
        else:
            break
        if t.line != last_line and t.col <= col0:
            break
        args.append(t.text)
        last_line = t.line
        j += 1
    return args, j


def scan_file(path, rel):
    with open(path, "r", encoding="utf-8", errors="replace") as fh:
        src = fh.read()
    masked = mask(src)
    toks = tokenize(masked)
    sites = []
    for i, t in enumerate(toks):
        canon = match_helper(t.text)
        if canon is None:
            continue
        args, j = consume_args(masked, toks, i)
        if not args:
            continue
        # `rtProgram rt c r e =` is the definition, not an application.
        if j < len(toks) and toks[j].kind == "op" and toks[j].text == "=":
            continue
        sites.append((rel, t.line, canon, " ".join(args)))
    return sites


def collect(src_dir, root):
    sites, files = [], set()
    for dirpath, dirnames, filenames in os.walk(src_dir):
        dirnames.sort()
        for name in sorted(filenames):
            if not name.endswith(".elm"):
                continue
            path = os.path.join(dirpath, name)
            rel = os.path.relpath(path, root)
            got = scan_file(path, rel)
            if got:
                files.add(rel)
            sites.extend(got)
    return sites, files


def rank(sites, minimum):
    groups = {}
    for rel, line, canon, args in sites:
        groups.setdefault((canon, args), []).append((rel, line))
    ranked = [(len(v), k, sorted(v)) for k, v in groups.items() if len(v) >= minimum]
    ranked.sort(key=lambda row: (-row[0], row[1][0], row[1][1], row[2]))
    return ranked


def site(row):
    return "%s:%d" % row


def main(argv):
    ap = argparse.ArgumentParser(add_help=True, description=__doc__.splitlines()[0])
    ap.add_argument("--root", default=None, help="repository root (default: script's parent)")
    ap.add_argument("--src", default=None, help="directory to scan (default: <root>/osier-compiler/src)")
    ap.add_argument("--min", type=int, default=2, help="minimum occurrences to report (default 2)")
    ap.add_argument("--summary", nargs="?", type=int, const=3, default=None,
                    metavar="N", help="print at most N groups (the build.sh wiring)")
    opts = ap.parse_args(argv)

    root = opts.root or os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    src_dir = opts.src or os.path.join(root, "osier-compiler", "src")
    if not os.path.isdir(src_dir):
        print("hoist-lint: no Elm sources at %s" % src_dir)
        return 0

    try:
        sites, _files = collect(src_dir, root)
    except OSError as exc:
        print("hoist-lint: skipped (%s)" % exc)
        return 0

    ranked = rank(sites, opts.min)
    if not ranked:
        print("hoist-lint: no repeated expensive-helper applications")
        return 0

    total = sum(count for count, _k, _v in ranked)
    helpers = sorted({k[0] for _c, k, _v in ranked})
    files = sorted({o[0] for _c, _k, occ in ranked for o in occ})
    if opts.summary is not None:
        shown = ranked[: max(0, opts.summary)]
        print("hoist-lint: %d repeated call groups / %d sites (%d helpers) — "
              "top %d, full report: tools/hoist-lint.py"
              % (len(ranked), total, len(helpers), len(shown)))
        for count, (canon, args), occ in shown:
            print("%5d  %s  %s" % (count, site(occ[0]), "%s %s" % (canon, args)))
        return 0

    width = len(str(ranked[0][0]))
    for count, (canon, args), occ in ranked:
        print("%*d  %s  %s" % (width, count, site(occ[0]), "%s %s" % (canon, args)))
        if len(occ) > 1:
            print("%salso: %s" % (" " * (width + 2), ", ".join(site(o) for o in occ[1:])))

    print("total: %d groups, %d sites, %d helpers, %d file%s"
          % (len(ranked), total, len(helpers), len(files), "" if len(files) == 1 else "s"))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
