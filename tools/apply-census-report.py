#!/usr/bin/env python3
"""apply-census-report.py — the JOIN of the apply-site census's two halves.

THE INSTRUMENT (QBE_APPLY_CENSUS=1; osier-compiler/apply-census.mid and
Mid.Qbe.Lower's `rtApply`): the lowerer emits ONE tick per generic apply site
AND one static note row per site; the runtime counts per id in a table the FIRST
tick mallocs, and `Rt.censApplyDump` (registered with libc `atexit`) prints the
fired sites' counts at exit.

  static  half, at the HEAD of the emitted .ssa, one line per site:
      # applysite: <id> <shape> <n> <arity> <tail> <callee> <defun>
  dynamic half, on the run's stderr, one line per site that fired:
      applysite: <id> <count>

THE REGEX this script reads the static half with — the DEFUN is "the rest of the
line" because a monomorphised clone's key embeds its type signature and so
contains spaces (`Prelude.foldl$(Int -> Int -> Int) -> Int -> List Int -> Int`):
      ^# applysite: (\\d+) (\\S+) (\\d+) (\\S+) (nontail|tail) (\\S+) (.*)$
and the dynamic half with `^applysite: (\\d+) (\\d+)$`.

HOW TO GET THE TWO FILES (the whole recipe; MEASURED at 13m44s for one fixture):
  1. emit the compiler knob-ON with the node lane — the ticks and the fragment
     ride the compiler's own program, so the artifact IS the instrument:
         jq --arg out E.ssa --arg entry NativeMain.main \\
            '.groups[0].output=$out | .groups[0].entry=$entry' \\
            osier-compiler/selfhost/manifest.json > emit.json
         QBE_APPLY_CENSUS=1 RUN_STACK_KB=131072 node osier-compiler/run.js --batch emit.json
  2. that emit is a compiler: vendor/qbe/qbe E.ssa > E.s && cc E.s -o elmc -lc -lm
  3. run it over ANY manifest with BOTH census knobs — QBE_APPLY_CENSUS is the
     COMPILE knob (already in the emit), QBE_ALLOC_CENSUS is the RUNTIME one
     (getenv, at the table's install):
         printf '%s\\n-> %s\\n' tests/elm-fixtures/fib.elm OUTF.ssa > tiny.manifest
         AOTRUN_ARGV=1 QBE_HEAP_MB=32768 QBE_ALLOC_CENSUS=1 \\
           ./elmc NativeMain.main --ssa Fib.fib tiny.manifest 2> dump.err
  4. python3 tools/apply-census-report.py E.ssa dump.err

THE COUNTING WINDOW (read this before believing a small number): the table is
`Rt.censInit`'s, installed by the FIRST HEAP ALLOCATION, so entries before that
moment are NOT counted, and a program that never allocates reports nothing. It is
the SAME window the allocation census's own `apply entries=`/`apply-tail
entries=` counters have — they read the same block — so THE COMPLETENESS CHECK
IS THE SUM: this script's per-site total must EQUAL those two counters added
(MEASURED exact at 560,175,657 entries). If it does not, the window truncated or
an id was lost, and the table is not to be trusted.

usage: apply-census-report.py <emit.ssa> <stderr-dump>
"""
import sys, re, collections

if len(sys.argv) != 3:
    sys.exit(__doc__.split('usage:')[-1].strip() or 2)
emit, dump = sys.argv[1], sys.argv[2]

sites = {}
pat = re.compile(r'^# applysite: (\d+) (\S+) (\d+) (\S+) (nontail|tail) (\S+) (.*)$')
for line in open(emit, encoding='utf8', errors='replace'):
    if not line.startswith('# applysite:'):
        if sites:
            break
        continue
    m = pat.match(line.rstrip('\n'))
    if not m:
        print('UNPARSED static row: %r' % line, file=sys.stderr)
        continue
    sid = int(m.group(1))
    sites[sid] = dict(id=sid, shape=m.group(2), n=int(m.group(3)),
                      arity=m.group(4), tail=m.group(5) == 'tail',
                      callee=m.group(6), defun=m.group(7))

counts = collections.Counter()
for line in open(dump, encoding='utf8', errors='replace'):
    m = re.match(r'^applysite: (\d+) (\d+)$', line.strip())
    if m:
        counts[int(m.group(1))] += int(m.group(2))

total = sum(counts.values())
nontail = sum(c for i, c in counts.items() if i in sites and not sites[i]['tail'])
tail = sum(c for i, c in counts.items() if i in sites and sites[i]['tail'])
uncounted = sum(c for i, c in counts.items() if i not in sites)

print('sites declared (static note) : %d' % len(sites))
print('sites that fired             : %d' % len(counts))
print('declared but never fired     : %d' % (len(sites) - len(counts)))
print('|apply| entries (dynamic sum): %d' % total)
print('  nontail                    : %d  (%.2f%%)' % (nontail, 100.0 * nontail / total if total else 0))
print('  tail                       : %d' % tail)
print('  id not in the static note  : %d  (a site past id 8191 is NOT ticked; this must be 0)' % uncounted)
print('  CHECK: this sum must equal the alloc census\'s `apply entries=` + `apply-tail entries=`')
print()

rows = sorted(counts.items(), key=lambda kv: -kv[1])
print('TOP 20 SITES by |apply| entries')
print('%-6s %-12s %-8s %-10s %-3s %-4s %-7s %s' % ('id', 'entries', 'share%', 'shape', 'n', 'ar', 'tail', 'defun / callee'))
top20 = 0
for sid, c in rows[:20]:
    s = sites.get(sid, dict(shape='?', n=0, arity='-', tail=False, callee='?', defun='?'))
    top20 += c
    print('%-6d %-12d %-8.2f %-10s %-3d %-4s %-7s %s%s' % (
        sid, c, 100.0 * c / total if total else 0, s['shape'], s['n'], s['arity'],
        'tail' if s['tail'] else 'nontail', s['defun'],
        ('' if s['callee'] == '-' else '  <- ' + s['callee'])))
print()
print('CONCENTRATION: top 20 of %d sites hold %d of %d entries = %.2f%%' % (
    len(sites), top20, total, 100.0 * top20 / total if total else 0))

by_shape = collections.Counter()
for sid, c in counts.items():
    by_shape[sites[sid]['shape'] if sid in sites else '?'] += c
print('\nBY HEAD SHAPE')
for k, v in by_shape.most_common():
    print('  %-12s %12d  %.2f%%' % (k, v, 100.0 * v / total if total else 0))

# saturation classification from the STATIC arity column
sat = collections.Counter()
for sid, c in counts.items():
    s = sites.get(sid)
    if not s or s['arity'] == '-':
        sat['unknown (callee not statically named)'] += c
    elif s['n'] < int(s['arity']):
        sat['under-applied per entry (a partial every time)'] += c
    elif s['n'] == int(s['arity']):
        sat['saturated (n == arity)'] += c
    else:
        sat['over-applied (n > arity)'] += c
print('\nSATURATION CLASS, from the note\'s <n> vs <arity> (static, sound per site)')
for k, v in sat.most_common():
    print('  %-48s %12d  %.2f%%' % (k, v, 100.0 * v / total if total else 0))

by_defun = collections.Counter()
for sid, c in counts.items():
    by_defun[sites[sid]['defun'] if sid in sites else '?'] += c
print('\nTOP 15 DEFUNS by |apply| entries')
for k, v in by_defun.most_common(15):
    print('  %-12d %8.2f%%  %s' % (v, 100.0 * v / total if total else 0, k))

static_callees = collections.Counter()
for sid, c in counts.items():
    if sid in sites and sites[sid]['callee'] != '-':
        static_callees[sites[sid]['callee']] += c
print('\nTOP 10 STATICALLY NAMED CALLEES (the callee-identity half)')
for k, v in static_callees.most_common(10):
    print('  %-12d %8.2f%%  %s' % (v, 100.0 * v / total if total else 0, k))
print('  named-callee mass total: %d (%.2f%%); unnamed (var/lam/other heads): %d' % (
    sum(static_callees.values()),
    100.0 * sum(static_callees.values()) / total if total else 0,
    total - sum(static_callees.values())))
