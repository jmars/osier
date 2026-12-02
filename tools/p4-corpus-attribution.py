#!/usr/bin/env python3
"""p4-corpus-attribution.py — the SCRIPTED attribution for P4's moved corpus.

    tools/p4-corpus-attribution.py <old-ssa-dir> <new-ssa-dir>

Both directories hold one `.ssa` per gate group (196 today), emitted by two
compilers: the tree with `Lower.slotGapColor = False` (the pre-P4 emit, which is
byte-identical to the frozen baseline by construction) and the same tree with
the pass ON.

WHY IT EXISTS.  P4 renumbers frame slots and deletes the padding slots that sat
below an observed (staging-captured) block.  A re-freeze nobody can read is a
promise, not evidence.  This script states exactly what P4 is allowed to change
and FAILS on anything else:

  (1) NO FUNCTION IS ADDED OR REMOVED — the pass moves slot numbers inside
      bodies, never whole defuns.

  (2) THE PROLOGUE MOVES AS A UNIT.  Per function: the slot-base defs
      (`%sK =l add %f, 8K`) are a DENSE enumeration `0..n-1` before and after
      (withPrologue regenerates them from the post-pass count), the `alloc8`
      constant is `24 + 8n` (the nativeFrameHdrBytes + slot area), and the new
      `n` is NEVER larger than the old one — the pass only reclaims padding.

  (3) EVERY OTHER LINE IS THE SAME LINE UNDER A SLOT PERMUTATION, and the
      permutation is recovered from the text itself: pairing the surviving
      lines old-to-new, every `%sK` (and every derived `%sK_j`) must correspond
      to exactly ONE `%sK'` in the same position, consistently across the whole
      function — the map must be a function AND injective.  So a changed
      opcode, a changed constant, a moved block or a slot that maps two ways is
      a FAIL, and nothing else is.

  (4) THREE LINE KINDS ARE ALLOWED TO DIFFER WITHOUT A RENAME, each for a
      stated reason: the slot defs and the prologue zero stores
      (`storel 0, %sK`) exist once per slot, so reclaiming a slot deletes one;
      and the live-watermark bump (`storel N, %lp`) carries the highest slot
      that definitely holds a Value, i.e. a slot NUMBER, so it moves with the
      renumbering.

  (5) A group that must FAIL to compile has its error payload pinned: those
      files are compared BYTE-FOR-BYTE.

WHAT IT DOES NOT PROVE.  Nothing about the runtime: only about the emit's
shape.  The move's SEMANTICS are the `p4slotgap` gate row (a two-capture
closure reads its second capture at base+8) and the native/interp gates'
expected outputs over the 57 corpus artifacts that carry the staging idiom.
"""
import os
import re
import sys

func_re = re.compile(r'^(?:export )?function (\S+) \$([A-Za-z0-9_.]+)\(')
slotdef_re = re.compile(r'^\t%(s\d+) =l add %f, (-?\d+)$')
zero_re = re.compile(r'^\tstorel 0, %(s\d+)$')
bump_re = re.compile(r'^\tstorel -?\d+, %lp$')
alloc_re = re.compile(r'^\t%f =l alloc8 (-?\d+)$')
slot_tok = re.compile(r'%(s\d+)')
deriv_tok = re.compile(r'%(s\d+_\d+)')
hdr = re.compile(r'^\t%f =l add %f, \d+$')


def split_funcs(lines):
    """[ (name, [lines]) ] in file order, for the `function $name(…) { … }` blocks."""
    out = []
    i = 0
    while i < len(lines):
        m = func_re.match(lines[i])
        if not m:
            i += 1
            continue
        name = m.group(2)
        body = []
        i += 1
        while i < len(lines) and not lines[i].startswith('}'):
            body.append(lines[i])
            i += 1
        i += 1
        out.append((name, body))
    return out


def prologue(body):
    """(slot-def indices, alloc8 constant, prologue line set) for one function."""
    idx = []
    alloc = None
    for l in body:
        m = slotdef_re.match(l)
        if m:
            if m.group(1) != 's%d' % (int(m.group(2)) // 8) or int(m.group(2)) % 8 != 0:
                return None, None, "slot def %r does not name slot %s" % (l, m.group(1))
            idx.append(int(m.group(2)) // 8)
            continue
        m = alloc_re.match(l)
        if m:
            alloc = int(m.group(1))
    return idx, alloc, None


def norm(body):
    """The body with the allowed-to-differ lines removed, per rule (4)."""
    return [l for l in body
            if not slotdef_re.match(l) and not zero_re.match(l)
            and not bump_re.match(l) and not alloc_re.match(l)]


def main(old_dir, new_dir):
    fails = []
    moved = []
    groups = sorted(f for f in os.listdir(old_dir) if f.endswith('.ssa'))
    for g in groups:
        op = os.path.join(old_dir, g)
        np = os.path.join(new_dir, g)
        if not os.path.exists(np):
            fails.append('%s: MISSING from the new emit' % g)
            continue
        old = open(op, errors='replace').read()
        new = open(np, errors='replace').read()
        if old == new:
            continue
        moved.append(g)
        if old.startswith('err ') or new.startswith('err '):
            fails.append('%s: an err payload moved (rule 5)' % g)
            continue
        of = split_funcs(old.split('\n'))
        nf = split_funcs(new.split('\n'))
        onames = [n for n, _ in of]
        nnames = [n for n, _ in nf]
        if onames != nnames:
            fails.append('%s: the function list moved (rule 1): %s' % (g, set(onames) ^ set(nnames)))
            continue
        for (name, ob), (_, nb) in zip(of, nf):
            if ob == nb:
                continue
            oidx, oalloc, oerr = prologue(ob)
            nidx, nalloc, nerr = prologue(nb)
            if oerr or nerr:
                fails.append('%s/%s: %s' % (g, name, oerr or nerr))
                continue
            if oidx != list(range(len(oidx))) or nidx != list(range(len(nidx))):
                fails.append('%s/%s: slot defs are not dense from 0 (a def line is missing)' % (g, name))
                continue
            if nalloc > oalloc:
                fails.append('%s/%s: the frame GREW %d -> %d (rule 2)' % (g, name, oalloc, nalloc))
                continue
            # `alloc8` is `24 + 8*nslots`, but a slot def is a DEAD pure def and
            # the peephole drops it when nothing reads the slot — so the def
            # count is a LOWER bound on nslots (MEASURED: the OLD
            # `Defuncv.overapp` frame is 120 B with 11 defs, its 12th slot dead
            # and its def line deleted).
            if (nalloc - 24) % 8 != 0 or (oalloc - 24) % 8 != 0:
                fails.append('%s/%s: alloc8 %d/%d is not 24 + 8k' % (g, name, oalloc, nalloc))
                continue
            if nidx and nidx[-1] >= (nalloc - 24) // 8:
                fails.append('%s/%s: a slot def is outside the frame' % (g, name))
                continue
            # the zero stores must only be for slots that still exist
            nslots = set(range((nalloc - 24) // 8))
            for l in nb:
                m = zero_re.match(l)
                if m and int(m.group(1)[1:]) not in nslots:
                    fails.append('%s/%s: a zero store for a slot that does not exist: %r' % (g, name, l))
            ob2, nb2 = norm(ob), norm(nb)
            if len(ob2) != len(nb2):
                fails.append('%s/%s: %d body lines -> %d (rule 3)' % (g, name, len(ob2), len(nb2)))
                continue
            fwd, back = {}, {}
            bad = False
            for a, b in zip(ob2, nb2):
                # a DERIVED temp (`%sK_j`) is not a slot key: the rename leaves
                # its NAME alone and moves only the base it adds to, so the two
                # sides must spell the same derived names.
                da, db = deriv_tok.findall(a), deriv_tok.findall(b)
                if da != db:
                    fails.append('%s/%s: a DERIVED temp name moved: %r vs %r' % (g, name, da, db))
                    bad = True
                    break
                pa = slot_tok.sub('@', deriv_tok.sub('@D', a))
                pb = slot_tok.sub('@', deriv_tok.sub('@D', b))
                if pa != pb:
                    fails.append('%s/%s: a NON-slot line changed:\n   - %r\n   + %r' % (g, name, a, b))
                    bad = True
                    break
                for sa, sb in zip(slot_tok.findall(deriv_tok.sub('@D', a)), slot_tok.findall(deriv_tok.sub('@D', b))):
                    seen = fwd.get(sa)
                    if seen is not None and seen != sb:
                        fails.append('%s/%s: slot %s maps to both %s and %s' % (g, name, sa, seen, sb))
                        bad = True
                        break
                    owner = back.get(sb)
                    if owner is not None and owner != sa:
                        fails.append('%s/%s: %s and %s both map to %s' % (g, name, owner, sa, sb))
                        bad = True
                        break
                    fwd[sa] = sb
                    back[sb] = sa
                if bad:
                    break
            if bad:
                continue
            for k, v in sorted(fwd.items()):
                if k == v:
                    continue
                if int(v[1:]) >= len(nidx) and len(nidx):
                    fails.append('%s/%s: %s -> %s is outside the new frame' % (g, name, k, v))
    print('groups: %d   moved: %d   FAILS: %d' % (len(groups), len(moved), len(fails)))
    for f in fails[:40]:
        print('FAIL', f)
    return 1 if fails else 0


if __name__ == '__main__':
    if len(sys.argv) != 3:
        print(__doc__)
        sys.exit(2)
    sys.exit(main(sys.argv[1], sys.argv[2]))
