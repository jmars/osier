#!/usr/bin/env python3
"""u1-corpus-attribution.py — the SCRIPTED attribution for a moved corpus.

    tools/u1-corpus-attribution.py <old-ssa-dir> <new-ssa-dir>

Both directories hold one `.ssa` per gate group (196 today), emitted by two
compilers — the base tree's and the changed tree's (tools/corpus-emit.sh's job
is just `node run.js` per group out of the gate's own manifest; a 2-line driver
is enough and it is not committed).

WHY IT EXISTS.  A re-freeze that nobody can read is a promise, not evidence: it
says "the emit moved" and nothing about WHERE.  This script answers that in the
two shapes U1's passes can produce, and FAILS on anything else.

THE RULES IT CHECKS

  P2 (dead defun elimination) — an INDEPENDENT reachability walk over the OLD
  artifact: roots are the exported functions, `main`, and every function a data
  item names (`l $name` outside a function), edges are the `$name` symbols any
  instruction mentions.  Every function the new emit dropped must be
  UNREACHABLE under that walk, and its name must not appear anywhere in the new
  text.  This is a second implementation of the rule, so it catches a pass that
  deleted something the emitter itself thinks is reachable.

  P1 (forwarding + the stride fold) — per KEPT function, the instruction-shape
  streams are compared after removing the two classes P1 deletes (a load, a
  constant `mul <stride>, <n>`) and wildcarding the two operands it rewrites (a
  blit's source, an add's second operand) and every temp/slot name.  A shape may
  also turn a TEMP into a CONSTANT (a forwarded load carrying a literal into its
  use site); a constant may never become a different constant, and nothing may
  become a temp.  A brand-new instruction, a changed opcode/callee/label, an
  ADDED function or a changed non-folded constant FAILS the run.

WHAT IT DOES NOT PROVE.  The renames themselves (a rename is invisible to a
shape comparison by construction): those are pinned by TestMain's u1Rows and by
the native/interp gates' expected outputs.  It also says nothing about the
runtime — only about the emit's shape.
"""
import collections
import difflib
import os
import re
import sys

func_re = re.compile(r'^(?:export )?function [^$]*\$([A-Za-z0-9_.]+)\(')
sym_re = re.compile(r'\$([A-Za-z0-9_.]+)')
tmp_re = re.compile(r'%([ts])(\d+)')
tok_re = re.compile(r'%[ts]|#[0-9]+|-?\d+|\$[A-Za-z0-9_.]+|@[A-Za-z0-9_.]+|[A-Za-z_][A-Za-z0-9_]*|\S')
LOAD = re.compile(r'^%\w+ =\w load\w+ ')
MULC = re.compile(r'^%\w+ =\w mul -?\d+, -?\d+$')


def split_funcs(lines):
    out = {}
    for i, l in enumerate(lines):
        m = func_re.match(l)
        if not m:
            continue
        end = len(lines)
        for j in range(i + 1, len(lines)):
            if lines[j] == '}':
                end = j + 1
                break
        out[m.group(1)] = (i, end)
    return out


def refs_of(body):
    return {m.group(1) for l in body for m in sym_re.finditer(l)}


def norm(body):
    out = []
    for l in body:
        if not l.strip() or l.lstrip().startswith('#'):
            continue
        t = l.strip()
        if LOAD.match(t) or MULC.match(t):
            continue
        s = tmp_re.sub(lambda m: '%' + m.group(1), t)
        if re.match(r'^%t =\w add ', s):
            parts = s.split(',')
            if len(parts) == 2:
                s = parts[0] + ',#'
        elif re.match(r'^blit ', s):
            parts = s.split(',')
            if len(parts) == 3:
                s = 'blit #,' + parts[1] + ',' + parts[2]
        out.append(s)
    return out


def compatible(a, b):
    if a == b:
        return True
    ta, tb = tok_re.findall(a), tok_re.findall(b)
    if len(ta) != len(tb):
        return False
    for x, y in zip(ta, tb):
        if x == y:
            continue
        if x in ('%t', '%s') and y in ('%t', '%s'):
            continue
        if x in ('%t', '%s') and re.match(r'^-?\d+$', y):
            continue
        return False
    return True


def main():
    old_dir, new_dir = sys.argv[1], sys.argv[2]
    arts = sorted(f for f in os.listdir(new_dir) if f.endswith('.ssa'))
    fails = []
    removed_total = 0
    for art in arts:
        op, npth = os.path.join(old_dir, art), os.path.join(new_dir, art)
        if not os.path.exists(op):
            fails.append((art, 'no old artifact'))
            continue
        ol = open(op).read().split('\n')
        nl = open(npth).read().split('\n')
        ofuncs, nfuncs = split_funcs(ol), split_funcs(nl)
        removed = [n for n in ofuncs if n not in nfuncs]
        added = [n for n in nfuncs if n not in ofuncs]
        if added:
            fails.append((art, 'functions ADDED: %s' % added))
            continue
        removed_total += len(removed)
        # ---- P2: independent reachability over the OLD artifact ----
        names = set(ofuncs)
        roots = {n for n, (a, _) in ofuncs.items()
                 if ol[a].startswith('export ') or n == 'main'}
        for l in ol:
            m = re.match(r'^\s+l \$([A-Za-z0-9_.]+)$', l)
            if m and m.group(1) in names:
                roots.add(m.group(1))
        edges = {n: (refs_of(ol[a:b]) & names) for n, (a, b) in ofuncs.items()}
        live, frontier = set(roots), list(roots)
        while frontier:
            n = frontier.pop()
            for t in edges.get(n, ()):
                if t not in live:
                    live.add(t)
                    frontier.append(t)
        bad = [n for n in removed if n in live]
        if bad:
            fails.append((art, 'removed but REACHABLE in old: %s' % bad[:5]))
            continue
        newtext = '\n'.join(nl)
        still = [n for n in removed
                 if re.search(r'\$' + re.escape(n) + r'(?![A-Za-z0-9_.])', newtext)]
        if still:
            fails.append((art, 'removed function still named: %s' % still[:5]))
            continue
        # ---- P1: kept functions, modulo loads / constant muls / rewritten operands ----
        broken = False
        for name, (na, nb) in nfuncs.items():
            oa, ob = ofuncs[name]
            co, cn = norm(ol[oa:ob]), norm(nl[na:nb])
            if co == cn:
                continue
            sm = difflib.SequenceMatcher(a=co, b=cn, autojunk=False)
            for op_, i1, i2, j1, j2 in sm.get_opcodes():
                if op_ == 'equal':
                    continue
                olds, news = co[i1:i2], cn[j1:j2]
                if op_ == 'replace' and len(olds) == len(news) and all(
                        compatible(a, b) for a, b in zip(olds, news)):
                    continue
                fails.append((art, 'shape in %s: %s -> %s' % (name, olds[:3], news[:3])))
                broken = True
                break
            if broken:
                break
    print('artifacts: %d   functions removed: %d' % (len(arts), removed_total))
    print('FAILS: %d' % len(fails))
    for f in fails[:10]:
        print('  ', f[0], str(f[1])[:300])
    return 1 if fails else 0


if __name__ == '__main__':
    sys.exit(main())
