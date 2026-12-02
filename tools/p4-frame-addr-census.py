#!/usr/bin/env python3
"""P4 GO/NO-GO: census `Bin _ _ Add (Tmp "f") (Con k)` — every frame-relative
address the coalescer's rename does NOT rewrite — over emitted QBE IL text.

The shape is read off the TEXT rather than the Il for one reason: the text is
what Print.elm makes of the Il instruction-for-instruction, and the text is what
qbe consumes, so the census is the number the backend sees.  The equivalence
argument is in the result node; the corroborating read is that rg over
Mid/Qbe/Lower.elm finds every Il-level constructor of `Add/Sub (Tmp "f")` and
none of them lives in a body.

CLASSES (per instruction line, inside a function's braces):
  SLOTDEF   `%sK =l add %f, 8K`   — the prologue's slot-base defs.  withPrologue
            GENERATES these from the post-coalesce nslots (Lower.elm's
            `slotDefs`), so a rename moves both the name and the offset
            together.  BENIGN and expected: one per slot per framed defun.
  FRAMEBASE `%f  =l add %f, 24`   — the PFrame header bump (nativeFrameHdrBytes),
            emitted right after `%f =l alloc8`.  Addresses the frame BASE, not a
            slot.  BENIGN.
  HEADER    `%lp|%fna|%fwa =l sub %f, N` — the frame header words (lp@24, fna@16,
            fwa@8), which the GC walker and the unlink read outside the text.
            ADJACENT SHAPE, not a slot address (plan §4(2)); counted, not a
            blocker for slot renumbering.
  RISK      every other `add %f, k` / `sub %f, k` — a literal %f-offset address
            the remap leaves untouched.  A slot reached this way keeps its OLD
            offset after renumbering (plan §5 R6, the wrong-frame-word class).

Usage: p4-frame-addr-census.py FILE.ssa...   (or - to read paths on stdin)
Exit: 0 = no RISK lines; 1 = RISK lines present (P4-alpha is unsound as stated).

MEASURED (handoff-optp4, main afc0d5b, compiler.js built from it):

  corpus 196 artifacts   SLOTDEF 235072  FRAMEBASE 34987  HEADER 108038  RISK 0
  selfhost emit          SLOTDEF 138294  FRAMEBASE  7202  HEADER  31077  RISK 0

and the completeness audit that makes RISK 0 a statement about ALL of the
text, not just the lines this regex happens to match: every line in those
files that mentions `%f` at all is an `add`/`sub` with a LITERAL (0 non-literal
or unclassified lines), 270059 add lines on the corpus = 235072 + 34987, and
108038 sub lines = HEADER exactly.  So the observed-slot renumbering has no
address the rename cannot follow.
"""
import re
import sys

RE_FUNC = re.compile(r'^(?:export\s+)?function\s')
RE_FP = re.compile(r'^\s*(?:%(\w+)\s+=\w\s+)?(add|sub)\s+(%f|-?\d+)\s*,\s*(%f|-?\d+)\s*$')


def dst_of(line):
    """The result temp of an instruction line, or '' for a bare/wild one."""
    i = line.find('=')
    if i < 0:
        return ''
    head = line[:i].strip()
    return head[1:] if head.startswith('%') else ''


def census(path, counts, hits):
    infunc = False
    with open(path, 'r', errors='replace') as fh:
        for no, line in enumerate(fh, 1):
            if not infunc:
                if RE_FUNC.match(line):
                    infunc = True
                continue
            if line.startswith('}'):
                infunc = False
                continue
            body = line.strip()
            m = RE_FP.match(body)
            if not m:
                continue
            op, a, b = m.group(2), m.group(3), m.group(4)
            # normalise to (temp-relative) op with %f on the left
            if a == '%f':
                k = int(b)
            elif b == '%f':
                k = int(a)
            else:
                continue
            dst = dst_of(body)
            if op == 'add' and dst == 'f':
                cls = 'FRAMEBASE'
            elif op == 'add' and k >= 0 and k % 8 == 0 and dst == 's%d' % (k // 8):
                cls = 'SLOTDEF'
            elif op == 'sub' and dst in ('lp', 'fna', 'fwa'):
                cls = 'HEADER'
            else:
                cls = 'RISK'
                hits.append((path, no, body))
            counts[cls] = counts.get(cls, 0) + 1


def main(argv):
    paths = [a for a in argv if a != '-']
    if '-' in argv:
        paths += [l.strip() for l in sys.stdin if l.strip()]
    counts, hits = {}, []
    for p in paths:
        census(p, counts, hits)
    print('files: %d' % len(paths))
    for cls in ('SLOTDEF', 'FRAMEBASE', 'HEADER', 'RISK'):
        print('%-9s %d' % (cls, counts.get(cls, 0)))
    for p, no, body in hits[:40]:
        print('RISK %s:%d %s' % (p, no, body))
    if len(hits) > 40:
        print('... %d more RISK lines' % (len(hits) - 40))
    return 1 if hits else 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
