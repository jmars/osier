#!/usr/bin/env python3
"""byte-namespace-rewrite.py — the REAL-ELM half of the DUAL STRING split.

`src/` spells the byte layer `ByteString.*` (the compiler's own text handling;
owner's rule, ledger #1423/#1424 + chat #673) and the Osier compiler resolves
those spellings through Lower/Resolve.elm's alias table.  `compiler.js` /
`test-compiler.js` are still built by REAL elm 0.19.2, which has no ByteString
module — so the seam expands a copy of src/ for elm and this script rewrites,
IN THAT COPY, every qualified `ByteString.<name>` back to `String.<name>`.

That is exactly today's compiler.js source: real elm's String is the UTF-16
surface it always was, so the bootstrap build is byte-identical to the one the
same tree made before the split (build.sh's md5 is the proof).

The rewrite is TOKEN-AWARE (Elm line comments, nested block comments, strings
with escapes and triple-quoted strings, char literals).  A `ByteString.` inside
a comment or a literal is left alone — it is prose, not a call.

Usage: byte-namespace-rewrite.py <expanded-src-dir>
Exit: 0 rewritten (or nothing to do), 2 usage/IO error.
"""

import os
import pathlib
import sys

# The two files the real-elm build must see unchanged: Prelude.elm is Osier's
# prelude (never imported by src/Main.elm), TestMain.elm is the suite and still
# uses real elm's String throughout (the brief pins it out of the split).
SKIP = {"Prelude.elm", "TestMain.elm"}

FROM = "ByteString."
TO = "String."


def rewrite(src):
    out = []
    i = 0
    n = len(src)
    while i < n:
        c = src[i]
        if c == "-" and src.startswith("--", i):
            j = src.find("\n", i)
            j = n if j < 0 else j
            out.append(src[i:j])
            i = j
            continue
        if src.startswith("{-", i):
            depth = 0
            j = i
            while j < n:
                if src.startswith("{-", j):
                    depth += 1
                    j += 2
                elif src.startswith("-}", j):
                    depth -= 1
                    j += 2
                    if depth == 0:
                        break
                else:
                    j += 1
            out.append(src[i:j])
            i = j
            continue
        if src.startswith('"""', i):
            j = src.find('"""', i + 3)
            j = n if j < 0 else j + 3
            out.append(src[i:j])
            i = j
            continue
        if c == '"':
            j = i + 1
            while j < n:
                if src[j] == "\\":
                    j += 2
                    continue
                if src[j] == '"':
                    j += 1
                    break
                j += 1
            out.append(src[i:j])
            i = j
            continue
        if c == "'":
            j = i + 1
            while j < n:
                if src[j] == "\\":
                    j += 2
                    continue
                if src[j] == "'":
                    j += 1
                    break
                j += 1
            out.append(src[i:j])
            i = j
            continue
        # A namespace prefix starts a TOKEN, so it must not END a name: neither
        # an identifier char (`MyByteString.` would be a different module) nor a
        # `.` (`a.ByteString.f` is a FIELD of `a`'s record — rewriting it to
        # `a.String.f` would change the program silently, and F7 of
        # handoff-dual-string-review is that latent trap).
        if (
            src.startswith(FROM, i)
            and i + len(FROM) < n
            and (src[i + len(FROM)].islower() or src[i + len(FROM)] == "_")
            and not (i > 0 and (src[i - 1].isalnum() or src[i - 1] in "_."))
        ):
            out.append(TO)
            i += len(FROM)
            continue
        out.append(c)
        i += 1
    return "".join(out)


def main(argv):
    if len(argv) != 2:
        sys.stderr.write("byte-namespace-rewrite: usage: %s <expanded-src-dir>\n" % argv[0])
        return 2
    root = pathlib.Path(argv[1])
    if not root.is_dir():
        sys.stderr.write("byte-namespace-rewrite: not a directory: %s\n" % root)
        return 2
    files = 0
    calls = 0
    for path in sorted(root.rglob("*.elm")):
        if path.name in SKIP:
            continue
        text = path.read_text()
        new = rewrite(text)
        if new != text:
            files += 1
            # each rewrite shortens "ByteString." (11) to "String." (7)
            calls += (len(text) - len(new)) // 4
            st = path.stat()
            path.write_text(new)
            # KEEP THE SOURCE MTIME: the seam copies with `cp -a`, and a
            # rewritten file that looked newer than the expander's elm-stuff
            # would rebuild the whole vendored parser on every call.
            os.utime(path, (st.st_atime, st.st_mtime))
    print(
        "byte-namespace-rewrite: %d file(s), ~%d qualified ByteString references -> String (the real-elm bootstrap copy)"
        % (files, calls)
    )
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
