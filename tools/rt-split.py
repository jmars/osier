#!/usr/bin/env python3
"""rt-split.py — the runtime's PART CUT, reproducible (mid-c modules S3b).

    tools/rt-split.py            # re-cut osier-compiler/runtime*.mid from the table below
    tools/rt-split.py --check    # verify the parts are the cut (no write)
    tools/rt-split.py --map      # print old single-file row -> <part>:<row>

WHY A SCRIPT.  The runtime is ONE module `Rt` delivered as a LIST of files
(§7 of docs/mid-c.md).  A cut is a readability choice with no semantic content:
the parts CONCATENATED are the module text, byte for byte, so the union the
compiler sees is unchanged and the emit cannot move (the corpus is the proof).
That property is only checkable if the cut is derivable, so the seam table
lives here rather than in a shell one-liner nobody kept.

THE TABLE is (file, first row, last row) over the CONCATENATION of the parts in
order — i.e. the old one-file `runtime.mid` rows.  Row 1 is part 1's first
line; the source's last row is its last (possibly empty) line, so the table is
a PARTITION: `''.join(parts) == source` holds by construction when every row is
claimed exactly once.

TWO REFUSALS, both structural rather than semantic:
  * a cut may not straddle a `// >>> QBE_W32-ONLY` / `QBE_W64-ONLY` /
    `QBE_MIDGC_YOUNG-ONLY` region — the width splice (`Rt.spliceArm`) and the
    nursery splice (`run.js`'s `spliceMidRegion`) both run PER PART and both
    refuse an unterminated region, so a straddling cut is a compile error;
  * every seam must start a top-level section banner (`// ===== ...`), which is
    where a defun list ends and the next one begins.
"""

import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
COMPILER = os.path.join(ROOT, 'osier-compiler')

# (name, first row, last row) — rows of the CONCATENATION, 1-based, inclusive.
PARTS = [
    ('runtime.mid',      1,    1068),   # front: module Rt, exports, decls, FFI boundary
    ('runtime-literals.mid',  1069, 2678),   # literals, text, printer
    ('runtime-registry.mid',  2679, 3527),   # tables: streams/intern/values/argv
    ('runtime-boot.mid',      3528, 5942),   # boot
    ('runtime-alloc.mid',     5943, 7194),   # the allocation/GC seats and the census
    ('runtime-nursery.mid',   7195, 8671),   # nursery, verifier
    ('runtime-float.mid',     8672, 9785),   # float kernel, comparisons, code-point strings
    ('runtime-roots.mid',     9786, 11630),  # the root registry and the frame machinery
    ('runtime-apply.mid',     11631, 12551), # the apply family and the tail-staging seat
    ('runtime-effect.mid',    12552, 15200), # the CEK effect host, the eval machine, the driver
]

BANNER = re.compile(r'^// =+ ')
MARK = re.compile(r'^// (>>>|<<<) (\S+)')


def source_rows(strict=True):
    rows = []
    for name, _, _ in PARTS:
        path = os.path.join(COMPILER, name)
        if not os.path.exists(path):
            # the FIRST cut: the table names parts that do not exist yet, and
            # the files that do hold the whole source between them
            if strict:
                raise FileNotFoundError(path)
            continue
        with open(path, encoding='utf-8') as f:
            text = f.read()
        # keep the trailing empty element so a part's last newline survives the
        # join (the union must be the old file's bytes, not "its lines")
        rows.extend(text.split('\n')[:-1])
    return rows


def regions(rows):
    out = []
    inside = None
    start = 0
    for i, line in enumerate(rows, 1):
        m = MARK.match(line.strip())
        if not m:
            continue
        if m.group(1) == '>>>' and inside is None:
            inside, start = m.group(2), i
        elif m.group(1) == '<<<' and inside is not None:
            out.append((inside, start, i))
            inside = None
    if inside is not None:
        out.append((inside, start, len(rows)))
    return out


def seams():
    return [first for _, first, _ in PARTS[1:]]


def check(rows):
    """No write: the table must be the current cut, and the cut must be legal."""
    problems = []
    if len(rows) != PARTS[-1][2]:
        problems.append('the parts hold %d rows, the table ends at row %d — a part is '
                        'missing or the cut moved' % (len(rows), PARTS[-1][2]))
    for name, first, last in PARTS:
        if first > last:
            problems.append('%s: empty range' % name)
    for cut in seams():
        line = rows[cut - 1]
        # a seam is a section boundary: a `// =====` banner, or a region's
        # `// >>>` begin marker — a region must not be split from its body, so
        # beginning a part AT the marker is the only legal cut there
        m = MARK.match(line.strip())
        opens = bool(BANNER.match(line)) or (m is not None and m.group(1) == '>>>')
        if not opens:
            problems.append('seam at row %d does not start a section banner: %r'
                            % (cut, line[:60]))
        for label, lo, hi in regions(rows):
            if lo < cut <= hi:
                problems.append('seam at row %d is inside a %s region (rows %d-%d)'
                                % (cut, label, lo, hi))
    return problems


def main(argv):
    mode = 'write'
    for arg in argv[1:]:
        if arg == '--check':
            mode = 'check'
        elif arg == '--map':
            mode = 'map'
        else:
            print('rt-split: unknown argument %r (--check, --map)' % arg, file=sys.stderr)
            return 2

    rows = source_rows(strict=False)
    problems = check(rows)
    if problems:
        for p in problems:
            print('rt-split: %s' % p, file=sys.stderr)
        return 1

    if mode == 'map':
        for name, first, last in PARTS:
            print('%s: rows %d-%d' % (name, first, last))
        return 0

    if mode == 'check':
        print('rt-split: OK — %d parts, %d rows, every seam legal'
              % (len(PARTS), len(rows)))
        return 0

    for name, first, last in PARTS:
        text = '\n'.join(rows[first - 1:last]) + '\n'
        with open(os.path.join(COMPILER, name), 'w', encoding='utf-8') as f:
            f.write(text)
        print('wrote %s: rows %d-%d (%d lines)' % (name, first, last, last - first + 1))
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
