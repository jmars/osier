#!/usr/bin/env python3
"""codegen-census.py — the instrument behind tools/qbe/qbe-codegen-2026-12-08.md.

Two questions about a QBE-produced .s:

  census <elmc.s> [...]        static spill/loop census per function, and the
                               instruction mix, for the whole dump or one seat.
  split  <emit1.ssa> <sym>...  of a function's stack-slot accesses, how many are
                               cells the IL asked for vs slots QBE's register
                               allocator invented. Replays ONE function through
                               `qbe -dS` with stubs for its callees; the "After
                               spilling" IL names every spill slot (S10, S12, …)
                               while the IL's own alloc8 region stays S0-relative.

A "slot access" is a memory operand with a NEGATIVE constant offset from %rbp or
%rsp: qbe's amd64/emit.c slot() emits exactly those (-4*(slot-s) from the frame
pointer, or from %rsp for a leaf function). Positive offsets are incoming stack
args, not slots.

Usage:
  python3 tools/qbe/codegen-census.py census /tmp/w776/elmc.s 25
  python3 tools/qbe/codegen-census.py split /tmp/w776/emit1.ssa q_Rt_x2egcMarkPtr
"""
import collections
import re
import subprocess
import sys

QBE = 'vendor/qbe/qbe'
FUNC_END = re.compile(r'^\.size ([^,]+), \.-')
SLOT = re.compile(r'(-?\d+)\(%(rbp|rsp)\)')
LABEL = re.compile(r'^(\S+):$')


# ---------------------------------------------------------------- the census
#
# qbe prints `.type NAME, @function` AFTER the body and `.size NAME, .-NAME`
# last, so a function is the buffer ending at its `.size` line; slice it from
# the `NAME:` label so the preceding data/labels are not counted.
def parse(path):
    funcs = collections.OrderedDict()
    buf = []
    with open(path, 'r', errors='replace') as f:
        for line in f:
            s = line.rstrip('\n')
            m = FUNC_END.match(s)
            if not m:
                buf.append(s)
                continue
            name = m.group(1)
            start = 0
            for i, l in enumerate(buf):
                if l == name + ':':
                    start = i + 1
                    break
            funcs[name] = buf[start:]
            buf = []
    return funcs


def classify(line):
    """'load' | 'store' | 'other' for an instruction touching a slot."""
    m = re.match(r'\t(\S+)\s+(.*)$', line)
    if not m:
        return 'other'
    parts = [p.strip() for p in m.group(2).rsplit(',', 1)]
    if len(parts) == 2:
        if SLOT.search(parts[1]) and not SLOT.search(parts[0]):
            return 'store'
        if SLOT.search(parts[0]) and not SLOT.search(parts[1]):
            return 'load'
    return 'other' if SLOT.search(m.group(2)) else 'none'


def census(body):
    insn = loads = stores = calls = frame = 0
    blocks = [('entry', [])]
    for line in body:
        s = line.strip()
        if not s or s.startswith('#') or s.startswith('/*'):
            continue
        m = LABEL.match(s)
        if m:
            blocks.append((m.group(1), []))
            continue
        if not line.startswith('\t'):
            continue
        insn += 1
        blocks[-1][1].append(s)
        if 'callq' in line:
            calls += 1
        m = re.match(r'^\tsubq \$(\d+), %rsp', line)
        if m:
            frame = int(m.group(1))
        k = classify(line)
        loads += k == 'load'
        stores += k == 'store'
    return dict(insn=insn, loads=loads, stores=stores, calls=calls, frame=frame,
                slots=loads + stores, blocks=blocks)


def loops(blocks):
    """Block labels that a branch reaches backwards (a real loop head)."""
    idx = {n.lstrip('.'): i for i, (n, _) in enumerate(blocks)}
    out = set()
    for i, (_, ins) in enumerate(blocks):
        for s in ins:
            for m in re.finditer(r'\bj\w+\s+\.?(Lbb\d+)\b', s):
                t = m.group(1)
                if t in idx and idx[t] <= i:
                    out.add(t)
    return out


def cmd_census(argv):
    path = argv[0]
    topn = int(argv[1]) if len(argv) > 1 else 20
    distinct = argv[2:]
    funcs = parse(path)
    rows = [(n, census(b)) for n, b in funcs.items()]
    tot_i = sum(c['insn'] for _, c in rows)
    tot_s = sum(c['slots'] for _, c in rows)
    withsp = sum(1 for _, c in rows if c['slots'])
    nloop = sum(1 for _, c in rows if loops(c['blocks']))
    print(f'functions={len(rows)} insns={tot_i} slot_ops={tot_s} '
          f'({100.0 * tot_s / max(tot_i, 1):.2f}% of insns) '
          f'funcs_with_slot={withsp} funcs_with_loop={nloop}')
    print()
    hdr = f'{"function":44s} {"insn":>7s} {"slot":>6s} {"%":>5s} {"frame":>6s} {"calls":>6s} {"loop":>5s}'
    print(hdr)
    for lab, sel in (('TOP BY SIZE', lambda c: -c['insn']),
                     ('TOP BY SLOT DENSITY (insn>=100)',
                      lambda c: -c['slots'] / max(c['insn'], 1))):
        print(f'--- {lab} ---')
        cand = [r for r in rows if sel(r[1]) and (lab.startswith('TOP BY SIZE') or r[1]['insn'] >= 100)]
        for n, c in sorted(cand, key=lambda r: sel(r[1]))[:topn]:
            print(f'{n:44s} {c["insn"]:7d} {c["slots"]:6d} '
                  f'{100.0 * c["slots"] / max(c["insn"], 1):5.1f} {c["frame"]:6d} '
                  f'{c["calls"]:6d} {len(loops(c["blocks"])):5d}')
    for want in distinct:
        for n, c in rows:
            if want in n:
                print(f'{n:44s} {c["insn"]:7d} {c["slots"]:6d} '
                      f'{100.0 * c["slots"] / max(c["insn"], 1):5.1f} {c["frame"]:6d} '
                      f'{c["calls"]:6d} {sorted(loops(c["blocks"]))}')


# ------------------------------------------------------------- the IL/QBE split
def il_functions(path):
    lines = open(path, 'r', errors='replace').read().split('\n')
    out, i = {}, 0
    while i < len(lines):
        m = re.match(r'^(?:export )?function \S+ \$(\S+)\(', lines[i])
        if not m:
            i += 1
            continue
        depth, j = 0, i
        while True:
            depth += lines[j].count('{') - lines[j].count('}')
            j += 1
            if depth == 0:
                break
        out[m.group(1)] = '\n'.join(lines[i:j])
        i = j
    return out


def stubs(text):
    """Definitions for every callee and data symbol the function names."""
    defs, out = {}, []
    for name, args in re.findall(r'call \$(\S+?)\(([^)]*)\)', text):
        if name in defs:
            continue
        ps = [f'{a.split()[0]} %p{k}' for k, a in enumerate(args.split(', '))] if args.strip() else []
        ret = 'l' if re.search(r'=\w+ call \$' + re.escape(name) + r'\b', text) else ''
        defs[name] = name
        out.append(f'export function {ret} ${name}({", ".join(ps)}) {{\n@start\n\t'
                   f'{"ret 0" if ret else "ret"}\n}}\n')
    for d in sorted(set(re.findall(r'\$([A-Za-z_][\w.]*)', text)) - set(defs)):
        if d.startswith('d'):
            out.append(f'data ${d} = align 8 {{ b "a", b 0 }}\n')
    return '\n'.join(out)


def cmd_split(argv):
    ssa, names = argv[0], argv[1:]
    funcs = il_functions(ssa)
    for name in names:
        if name not in funcs:
            print(f'{name}: not a function in {ssa}')
            continue
        text = funcs[name]
        with open('/tmp/codegen-census-one.ssa', 'w') as f:
            f.write(text + '\n' + stubs(text))
        r = subprocess.run([QBE, '-dS', '/tmp/codegen-census-one.ssa'],
                           capture_output=True, text=True)
        if r.returncode != 0:
            print(f'{name}: qbe -dS failed: {r.stderr.strip()[:200]}')
            continue
        seg = r.stderr[r.stderr.index('> After spilling:'):]
        k = seg.find('> Loop information:', 10)
        if k > 0:
            seg = seg[:k]
        c = collections.Counter()
        for m in re.finditer(r'(?:\[[^\]]*?\b(S\d+)\]|\b(S\d+)\b)', seg):
            c[m.group(1) or m.group(2)] += 1
        cells = c.pop('S0', 0)
        spills = sum(c.values())
        print(f'{name}: slotrefs={cells + spills} IL-cells={cells} '
              f'({100 * cells / max(cells + spills, 1):.0f}%) '
              f'qbe-spills={spills} ({100 * spills / max(cells + spills, 1):.0f}%) '
              f'slots={len(c)}')


def main():
    if len(sys.argv) < 2 or sys.argv[1] not in ('census', 'split'):
        print(__doc__)
        return 2
    {'census': cmd_census, 'split': cmd_split}[sys.argv[1]](sys.argv[2:])
    return 0


if __name__ == '__main__':
    sys.exit(main())
