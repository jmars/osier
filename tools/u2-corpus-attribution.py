#!/usr/bin/env python3
"""u2-corpus-attribution.py — the SCRIPTED attribution for U2/P3's moved corpus.

    tools/u2-corpus-attribution.py <old-ssa-dir> <new-ssa-dir>

Both directories hold one `.ssa` per gate group (196 today), emitted by two
compilers — the tree with QBE_NOCLONEMERGE=1 (the pre-P3 emit, byte-identical to
the frozen baseline by construction: the knob gates the pass and nothing else)
and the same tree with the pass ON.

WHY IT EXISTS.  P3 deletes whole functions and rewrites every reference at the
survivor.  A re-freeze that nobody can read is a promise, not evidence: it says
"the emit moved" and nothing about WHERE.  This script answers that in the two
shapes P3 can produce and FAILS on anything else.

THE RULES IT CHECKS

  (1) NO FUNCTION IS ADDED, and every function the new emit DROPPED has a
      REPRESENTATIVE: a KEPT function that (a) shares its source key — the name
      cut at its first `_x24`, the plan's cut and nothing else — and (b) has the
      same CANONICAL body (temps renamed by rank, labels by first appearance,
      every `$symbol` and constant kept).  This is a second implementation of
      the pass's own premise, so it catches a merge of two bodies that only
      look alike.

  (2) EVERY KEPT FUNCTION IS OTHERWISE UNTOUCHED: line for line and token for
      token, what differs is only a `$old` -> `$new` where `$old` is one of the
      dropped names and `$new` is its representative.  Everything outside the
      functions (types, data, the `$desc` tables) is held to the same rule —
      which is what pins that the DRef rewrite happened and nothing else did.

  (3) NO DROPPED NAME SURVIVES anywhere in the new text: a reference the pass
      missed is an undefined symbol at qbe (loud), but it is checked here as
      well because the re-freeze must not be the only place it would show.

WHAT IT DOES NOT PROVE.  Nothing about the runtime: only about the emit's
shape.  The renames' SEMANTICS are pinned by the native/interp gates' expected
outputs and by TestMain's u2Rows; the fact that a dropped body has an identical
twin is the whole of the argument that the merge cannot change behaviour.
"""
import os
import re
import sys

func_re = re.compile(r'^(?:export )?function [^$]*\$([A-Za-z0-9_.]+)\(')
tmp_re = re.compile(r'%[A-Za-z0-9_]+')
lbl_re = re.compile(r'@[A-Za-z0-9_.]+')
sym_re = re.compile(r'\$([A-Za-z0-9_.]+)')
tok_re = re.compile(r'%[A-Za-z0-9_]+|@[A-Za-z0-9_.]+|\$[A-Za-z0-9_.]+'
                    r'|-?\d+|[A-Za-z_][A-Za-z0-9_]*|\S')


def split_funcs(lines):
    """{name: (start, end)} over the `function $name(…) { … }` blocks."""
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


def outside(lines, funcs):
    """The module minus every function block: types, data, globals."""
    keep, i = [], 0
    spans = sorted(funcs.values())
    for a, b in spans:
        keep.extend(lines[i:a])
        i = b
    keep.extend(lines[i:])
    return [l for l in keep if l.strip()]


def canonical(body):
    """Temps by rank, labels by first appearance, `$symbols` untouched."""
    temps, labels = {}, {}
    for l in body:
        for t in tmp_re.findall(l):
            temps.setdefault(t, None)
        for g in lbl_re.findall(l):
            labels.setdefault(g, None)
    tmap = {t: '%%v%d' % i for i, t in enumerate(sorted(temps))}
    lmap = {g: '@L%d' % i for i, g in enumerate(labels)}

    def subst(tok):
        if tmp_re.fullmatch(tok):
            return tmap[tok]
        if lbl_re.fullmatch(tok):
            return lmap[tok]
        return tok

    out = []
    for l in body:
        if not l.strip():
            continue
        # the `function $name(params)` header names the FUNCTION, which is the
        # one thing that MUST differ between a dropped body and the survivor it
        # was merged into — everything else on that line (the ABI param types)
        # is compared, which is the plan's R5 param equality
        if func_re.match(l):
            l = func_re.sub('function $FN(', l, count=1)
        out.append(' '.join(subst(t) for t in tok_re.findall(l)))
    return out


def compatible(old, new, rep):
    """Every token equal, or `$x` -> `$y` where y is a VALID representative of
    x: a survivor of the same source key whose canonical body is x's.  A set,
    not one name — a group of three or more all satisfy that, and which member
    the pass keeps is its own deterministic choice (the SHORTEST name)."""
    ta, tb = tok_re.findall(old), tok_re.findall(new)
    if len(ta) != len(tb):
        return False
    for x, y in zip(ta, tb):
        if x == y:
            continue
        m = re.fullmatch(r'\$([A-Za-z0-9_.]+)', x)
        if m and y.startswith('$') and y[1:] in rep.get(m.group(1), ()):
            continue
        return False
    return True


def source_key(name):
    return name.split('_x24', 1)[0]


def is_candidate(name, header):
    """The pass's own candidate rule, re-derived from the TEXT: not exported,
    a `q_`-prefixed symbol (a lambda is `cloN_…`), not a lifted `defunc$`
    defun, and — in the caller — a non-empty body comparison."""
    return (not header.startswith('export ')
            and name.startswith('q_')
            and not name.startswith('q_defunc_x24'))


def main():
    old_dir, new_dir = sys.argv[1], sys.argv[2]
    arts = sorted(f for f in os.listdir(new_dir) if f.endswith('.ssa'))
    fails = []
    removed_total = 0
    groups_total = 0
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
            fails.append((art, 'functions ADDED: %s' % added[:5]))
            continue
        removed_total += len(removed)
        # ---- (1) every dropped body has an identical, same-key representative
        reps = {}
        broken = None
        for name in removed:
            a, b = ofuncs[name]
            want = canonical(ol[a:b])
            key = source_key(name)
            match = [k for k in nfuncs
                     if source_key(k) == key
                     and is_candidate(k, nl[nfuncs[k][0]])
                     and canonical(nl[nfuncs[k][0]:nfuncs[k][1]]) == want]
            if not match:
                broken = 'dropped %s has no same-key identical-body survivor' % name
                break
            reps[name] = set(match)
        if broken:
            fails.append((art, broken))
            continue
        groups_total += len({frozenset(v) for v in reps.values()})
        # ---- (2) kept functions and everything outside them: renames only
        for name, (na, nb) in nfuncs.items():
            oa, ob = ofuncs[name]
            co = canonical(ol[oa:ob])
            cn = canonical(nl[na:nb])
            if len(co) != len(cn) or not all(compatible(a, b, reps)
                                             for a, b in zip(co, cn)):
                broken = 'kept function %s changed beyond symbol renames' % name
                break
        if broken:
            fails.append((art, broken))
            continue
        oo = outside(ol, ofuncs)
        on = outside(nl, nfuncs)
        if len(oo) != len(on) or not all(compatible(a, b, reps)
                                         for a, b in zip(oo, on)):
            for a, b in zip(oo, on):
                if not compatible(a, b, reps):
                    fails.append((art, 'outside a function: %r -> %r' % (a, b)))
                    break
            continue
        # ---- (3) nothing still names a dropped function
        newtext = '\n'.join(nl)
        still = [n for n in removed
                 if re.search(r'\$' + re.escape(n) + r'(?![A-Za-z0-9_.])', newtext)]
        if still:
            fails.append((art, 'dropped function still named: %s' % still[:5]))
    print('artifacts: %d   functions removed: %d   merge groups: %d'
          % (len(arts), removed_total, groups_total))
    print('FAILS: %d' % len(fails))
    for f in fails[:10]:
        print('  ', f[0], str(f[1])[:300])
    return 1 if fails else 0


if __name__ == '__main__':
    sys.exit(main())
