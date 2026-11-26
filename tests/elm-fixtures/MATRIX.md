<!-- GENERATED FILE — DO NOT EDIT BY HAND.
     Regenerate with: tools/gen-fixture-matrix.sh
     Staleness check: tools/gen-fixture-matrix.sh --check -->

# The fixture-gate matrix (machine-readable counterpart of Appendix A)

Every check the language gate REGISTERS, in declaration order. Generated from
the gate's own registration calls, not copied by hand:

```sh
tools/gen-fixture-matrix.sh            # write this file
tools/gen-fixture-matrix.sh --check    # fail if this file is stale
tools/gen-fixture-matrix.sh --stdout   # print it
```

The dump it is rendered from (no elm/node/jq needed in that mode):

```sh
ELM_GATE_MATRIX=/tmp/matrix.tsv tests/elm-fixtures/run-elm-gate.sh
```

**535 registered checks.** Run from the repo root, the gate prints
`PASS=535 FAIL=0` on the frozen artifact. `docs/research/osier-paper.md`
**Appendix A** is the paper's prose counterpart: the *designed* programs the
paper cites, with the claim each one pins. Appendix A is a selected subset;
this file is the complete registry. Where the two disagree, **this file and the
gate win** — the gate is the oracle, and `tools/gen-fixture-matrix.sh --check`
fails loudly rather than letting this listing go stale.

## How to read a row

| column | meaning |
|---|---|
| `check` | the name the gate prints (`PASS <name> …`) |
| `kind` | the gate function that registered it (see the mapping below) |
| `entry point` | the function the gate calls; `<Module>.<fn>` is resolved from the fixture's `module` header |
| `expected` | what must be observed: a single-line printed value, an escaped multi-line value (`\n`), or a substring the compile error must contain |
| `args` | argv passed to the entry point |
| `stdin` | file under `input/` redirected into the compiled binary |
| `fixture` | the fixture source |

| `kind` (registered by) | dispatcher kind | what it asserts |
|---|---|---|
| `run` | `natrun` | the fixture builds through the QBE backend (elm `->` .ssa `->` vendored qbe `->` cc + rt.o) and the binary must print `expected` — the gate's execution model since the interpreter retired at P8 |
| `run2` | `natrun2` | multi-module: `fixture` compiled *with* its aux module, then as `run` |
| `run_io` | `natio` | as `run`, with stdin redirected from `input/<stdin>` |
| `run_pipe` | `natpipe` | stage 7C: as `run`, but stdin is a PIPE fed by a slow producer (`he`, 50 ms, `llo`), so the fixture's `readFile` SUSPENDS on EAGAIN and the host's fd table (`rebuildPollfds` -> `poll` -> `drainReady`) is the only way the value completes — the one row that reaches the poll machinery |
| `compile_clean` | `ok` | compilation must yield a real output, not an `err …` payload (no value check — the fixture's value cannot be driven from argv) |
| `compile_error` | `err` | compilation must emit `err <message>` containing `expected` |
| `out_cmp` | `cmp` | the raw file an earlier run wrote must equal its `expected/*.txt` bytes |
| `runhost` | `nathost` | stage 7D: as `run`, but for a `Platform.program` fixture that drives `TaskExec` through the EFFECT HOST (every pre-existing `exec*` row is a `Platform.worker`, which runs the plan SYNCHRONOUSLY through the `exec-plan` prim and never reaches the leaf). `exechost` covers the async arm (out accumulator growth past 64 KiB, non-empty captured stderr, a non-zero exit code from `WIFEXITED`); `execfallback` covers the plan-shape predicate's negative arm (a pipeline must take the synchronous fallback). Both build their own binary |
| `sigdeath` | `natsig` | a child that dies BY SIGNAL must be reported as `128+signum` (builds its own binary; `expected` = the `<code>|<out>|<err>` tuple): `sh -c 'kill -9 $$'` is reaped WIFSIGNALED, so the code must be 137 — a decoder without `waitStatusCode`'s signal arm answers `EXITSTATUS(9) = 0` |
| `natdepth` | `natdepth` | deep NON-tail recursion past the C-stack budget must be LOUD (builds its own binary via `tools/qbe/qbe-mk.sh`; `args` = control-depth past-depth deep-depth): the control prints `expected` under the check's own 1 MiB `ulimit -s` (`QBE_NO_RLIMIT=1`); past the boundary the process exits non-zero with the `native stack depth exceeded` diagnostic on stderr and no value on stdout; deep-depth must still complete at the driver's r

## The registered checks

| # | check | kind | entry point | expected | args | stdin | fixture |
|---:|---|---|---|---|---|---|---|
| 1 | `fib` | `run` | `fib` | `55` | `10` | — | `fib.elm` |
| 2 | `rtl1` | `run` | `main` | `7` | — | — | `rtl1.elm` |
| 3 | `rtl2` | `run` | `main` | `-7` | — | — | `rtl2.elm` |
| 4 | `sub` | `run` | `sub` | `7` | `10 3` | — | `sub.elm` |
| 5 | `sub` | `run` | `sub` | `-7` | `3 10` | — | `sub.elm` |
| 6 | `div` | `run` | `main` | `14` | — | — | `div.elm` |
| 7 | `nested` | `run` | `main` | `7` | — | — | `nested.elm` |
| 8 | `closure` | `run` | `main` | `8` | — | — | `closure.elm` |
| 9 | `letread` | `run` | `main` | `-1` | — | — | `letread.elm` |
| 10 | `letclosure` | `run` | `main` | `18` | — | — | `letclosure.elm` |
| 11 | `letdeeprec` | `run` | `main` | `20000` | — | — | `letdeeprec.elm` |
| 12 | `lexselftail` | `run` | `main` | `500500` | — | — | `lexselftail.elm` |
| 13 | `applytwice` | `run` | `main` | `12` | — | — | `applytwice.elm` |
| 14 | `countdown` | `run` | `countdown` | `0` | `100000` | — | `countdown.elm` |
| 15 | `eqlist` | `run` | `main` | `true` | — | — | `eqlist.elm` |
| 16 | `const` | `run` | `answer` | `42` | — | — | `const.elm` |
| 17 | `partial` | `run` | `main` | `8` | — | — | `partial.elm` |
| 18 | `subpartial` | `run` | `main` | `2` | — | — | `subpartial.elm` |
| 19 | `overapply` | `run` | `main` | `10` | — | — | `overapply.elm` |
| 20 | `curry` | `run` | `main` | `3` | — | — | `curry.elm` |
| 21 | `opvalue` | `run` | `main` | `3` | — | — | `opvalue.elm` |
| 22 | `crossref` | `run` | `main` | `42` | — | — | `crossref.elm` |
| 23 | `selfqual` | `run` | `main` | `42` | — | — | `selfqual.elm` |
| 24 | `listcase` | `run` | `main` | `15` | — | — | `listcase.elm` |
| 25 | `adteval` | `run` | `main` | `20` | — | — | `adteval.elm` |
| 26 | `adtcase` | `run` | `main` | `13` | — | — | `adtcase.elm` |
| 27 | `letcase` | `run` | `main` | `4` | — | — | `letcase.elm` |
| 28 | `countcase` | `run` | `main` | `0` | — | — | `countcase.elm` |
| 29 | `symeq` | `run` | `main` | `1` | — | — | `symeq.elm` |
| 30 | `fdstream` | `run` | `main` | `1` | — | — | `fdstream.elm` |
| 31 | `patterns` | `run` | `main` | `1151` | — | — | `patterns.elm` |
| 32 | `boolcase` | `run` | `main` | `0` | — | — | `boolcase.elm` |
| 33 | `records` | `run` | `main` | `40` | — | — | `records.elm` |
| 34 | `shortcircuit` | `run` | `main` | `1` | — | — | `shortcircuit.elm` |
| 35 | `biglist` | `run` | `main` | `2003000` | — | — | `biglist.elm` |
| 36 | `strings` | `run` | `main` | `"6:5:x, y, z"` | — | — | `strings.elm` |
| 37 | `multimod` | `run2` | `main` | `42` | — | — | `multimod.elm` |
| 38 | `floatlit` | `run` | `main` | `2.0` | — | — | `floatlit.elm` |
| 39 | `floatarith` | `run` | `main` | `4.0` | — | — | `floatarith.elm` |
| 40 | `floatdiv` | `run` | `main` | `3.5` | — | — | `floatdiv.elm` |
| 41 | `floatmix` | `run` | `main` | `3.5` | — | — | `floatmix.elm` |
| 42 | `floatcmp` | `run` | `main` | `true` | — | — | `floatcmp.elm` |
| 43 | `floatfun` | `run` | `area` | `12.0` | `2.0` | — | `floatfun.elm` |
| 44 | `floatpartial` | `run` | `main` | `3.5` | — | — | `floatpartial.elm` |
| 45 | `floatineq` | `run` | `main` | `true` | — | — | `floatineq.elm` |
| 46 | `tofloatexp` | `intproc` | `e6022` | `0\|"6.022e+23"\|` | — | — | `tofloatexp.elm` |
| 47 | `tofloatexp` | `intproc` | `eneg7` | `0\|"1e-7"\|` | — | — | `tofloatexp.elm` |
| 48 | `tofloatexp` | `intproc` | `denormal` | `0\|"4.9406564584124655e-16"\|` | — | — | `tofloatexp.elm` |
| 49 | `tofloatexp` | `intproc` | `negfrac` | `0\|"-0.0025"\|` | — | — | `tofloatexp.elm` |
| 50 | `tofloatexp` | `intproc` | `plain` | `0\|"1.602177"\|` | — | — | `tofloatexp.elm` |
| 51 | `tofloatexp` | `intproc` | `bigexp` | `0\|"1e+22 1e+23"\|` | — | — | `tofloatexp.elm` |
| 52 | `tofloatexp` | `intproc` | `tinyexp` | `0\|"1e-22"\|` | — | — | `tofloatexp.elm` |
| 53 | `tofloatexp` | `intproc` | `bits` | `0\|"ok ok ok ok ok ok ok ok"\|` | — | — | `tofloatexp.elm` |
| 54 | `tofloatexp` | `intproc` | `rejects` | `0\|"Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing"\|` | — | — | `tofloatexp.elm` |
| 55 | `typelit` | `intproc` | `floatarg` | `0\|4.0\|` | — | — | `typelit.elm` |
| 56 | `typelit` | `intproc` | `intarg` | `0\|4\|` | — | — | `typelit.elm` |
| 57 | `typelit` | `intproc` | `flexlit` | `0\|3\|` | — | — | `typelit.elm` |
| 58 | `typelit` | `intproc` | `negfloat` | `0\|-3.0\|` | — | — | `typelit.elm` |
| 59 | `typelit` | `intproc` | `negint` | `0\|-3\|` | — | — | `typelit.elm` |
| 60 | `monolit` | `intproc` | `main` | `0\|6765\|` | — | — | `monolit.elm` |
| 61 | `mxint` | `run` | `main` | `175` | — | — | `mxint.elm` |
| 62 | `mxstring` | `run` | `main` | `"2:Ann, Bo\|Hi Ann!"` | — | — | `mxstring.elm` |
| 63 | `iofile` | `run_io` | `main` | `"echo:hello\n"` | — | `hello.txt` | `iofile.elm` |
| 64 | `iofile` | `out_cmp` | — | — | — | — | — |
| 65 | `ioecho` | `run_io` | `main` | `hello\nworld\n2` | — | `echo.txt` | `ioecho.elm` |
| 66 | `readfile` | `run` | `main` | `runtime: cannot open file for read-file-as-string\n"hello=[hello\n] missing=[] empty=[] big=70000/tail-ok"` | — | — | `readfile.elm` |
| 67 | `taskpure` | `run` | `main` | `42` | — | — | `taskpure.elm` |
| 68 | `taskseq` | `run` | `main` | `6` | — | — | `taskseq.elm` |
| 69 | `taskattempt` | `run` | `main` | `"boom"` | — | — | `taskattempt.elm` |
| 70 | `execpipe` | `run` | `main` | `"0\|ho\|"` | — | — | `execpipe.elm` |
| 71 | `execenv` | `run` | `main` | `"hello\|1\|/tmp"` | — | — | `execenv.elm` |
| 72 | `execglob` | `run` | `main` | `"tests/elm-fixtures/globdir/?\|.\ntests/elm-fixtures/globdir/*\|.,..,x.txt\ntests/elm-fixtures/globdir/.*\|.,..\nexecbig.txt,execchain.txt,execenv.txt,execfallback.out.txt,execfallback.txt,execglob.txt,exechost.txt,execmal.txt,execnofile.txt,execpipe.txt,execsubchain.txt"` | — | — | `execglob.elm` |
| 73 | `asyncorder` | `run` | `main` | `"file,ran"` | — | — | `asyncorder.elm` |
| 74 | `fastexec` | `run` | `main` | `"0\|hi\n\|"` | — | — | `fastexec.elm` |
| 75 | `exechost` | `runhost` | `main` | `"3\|88894\|12345678910\|oops"` | — | — | `exechost.elm` |
| 76 | `execfallback` | `runhost` | `main` | `"ok"` | — | — | `execfallback.elm` |
| 77 | `execfallback` | `out_cmp` | — | — | — | — | — |
| 78 | `execmal` | `run` | `main` | `qbe-rt: qbe-rt: halt (a Mid prim reached its halt arm)` | — | — | `execmal.elm` |
| 79 | `execchain` | `run` | `main` | `"0\|start\nor-ran\nend\n\|"` | — | — | `execchain.elm` |
| 80 | `execsubchain` | `run` | `main` | `"0\|a\nb\n\|"` | — | — | `execsubchain.elm` |
| 81 | `execbig` | `run` | `main` | `"0\|168894\|0"` | — | — | `execbig.elm` |
| 82 | `execnofile` | `run` | `main` | `"1\|\|Input redirect file not found: no-such-file.txt\n"` | — | — | `execnofile.elm` |
| 83 | `asyncpure` | `run` | `main` | `"abc"` | — | — | `asyncpure.elm` |
| 84 | `signaldeath` | `sigdeath` | `main` | `"137\|\|"` | — | — | `signaldeath.elm` |
| 85 | `signaldeathasync` | `sigdeath` | `main` | `"137\|\|"` | — | — | `signaldeathasync.elm` |
| 86 | `dup` | `compile_error` | — | `duplicate top-level definition in Dup: f` | — | — | `dup.elm` |
| 87 | `shadowerr` | `compile_error` | — | `is both a top-level definition and imported via` | — | — | `shadowerr.elm` |
| 88 | `shadowtyperr` | `compile_error` | — | `is both a top-level definition and imported via` | — | — | `shadowtyperr.elm` |
| 89 | `ambimperr` | `compile_error` | — | `from two different modules` | — | — | `ambimperr.elm` |
| 90 | `cmporder` | `run` | `main` | `"LT GT EQ LT EQ LT GT EQ LT EQ LT EQ GT LT EQ LT LT EQ"` | — | — | `cmporder.elm` |
| 91 | `resultmaybe` | `run` | `main` | `"42 7 12 N 1 0 7 N 123 O42 E 9 5 O42 E E4 77 N O8 E 1 0 O6"` | — | — | `resultmaybe.elm` |
| 92 | `dictbasic` | `run` | `main` | `-1956` | — | — | `dictbasic.elm` |
| 93 | `setops` | `run` | `main` | `168` | — | — | `setops.elm` |
| 94 | `dictstress` | `run` | `main` | `1533354` | — | — | `dictstress.elm` |
| 95 | `bitwise` | `run` | `main` | `446` | — | — | `bitwise.elm` |
| 96 | `arraybasic` | `run` | `main` | `20799` | — | — | `arraybasic.elm` |
| 97 | `arraystress` | `run` | `main` | `7947531` | — | — | `arraystress.elm` |
| 98 | `vecfill` | `run` | `fill` | `499999500000` | `1000000` | — | `vecfill.elm` |
| 99 | `strunit` | `run` | `main` | `"111111111111111111111111111111111111111111111111111\|42.5\|2.0\|  一"` | — | — | `strunit.elm` |
| 100 | `p2pad` | `run` | `main` | `"11111111111111\|========================================\|    ab\|ab    "` | — | — | `p2pad.elm` |
| 101 | `nowunit` | `run` | `main` | `"now-ok order-ok"` | — | — | `nowunit.elm` |
| 102 | `progio` | `run_hostio` | `main` | `echo:01234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789\n"01234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789\|set\|pid-ok\|/tmp"` | — | `progio.txt` | `progio.elm` |
| 103 | `progio` | `out_cmp` | — | — | — | — | — |
| 104 | `readpipe` | `run_pipe` | `main` | `"pipe=[hello] big=70000"` | — | — | `readpipe.elm` |
| 105 | `dirunit` | `run` | `main` | `"alpha.txt,beta.txt,gamma/"` | — | — | `dirunit.elm` |
| 106 | `statunit` | `run` | `main` | `"s12-ok nd-ok reg-ok treg-ok mtime-ok s8-ok dir-ok nfile-ok tdir-ok miss-ok"` | — | — | `statunit.elm` |
| 107 | `statplus` | `run` | `main` | `"statplus-ok"` | — | — | `statplus.elm` |
| 108 | `rowpoly` | `run` | `main` | `34` | — | — | `rowpoly.elm` |
| 109 | `extrec` | `run` | `main` | `29` | — | — | `extrec.elm` |
| 110 | `insrec` | `run` | `main` | `105` | — | — | `insrec.elm` |
| 111 | `remrec` | `run` | `main` | `8` | — | — | `remrec.elm` |
| 112 | `rmprobe` | `run` | `main` | `6` | — | — | `rmprobe.elm` |
| 113 | `scopedup` | `run` | `main` | `17` | — | — | `scopedup.elm` |
| 114 | `recalias` | `run` | `main` | `33` | — | — | `recalias.elm` |
| 115 | `appendres` | `run` | `main` | `5` | — | — | `appendres.elm` |
| 116 | `tyerr_update_missing_field` | `compile_error` | — | `does not have field` | — | — | `tyerr_update_missing_field.elm` |
| 117 | `tyerr_ambiguous_append` | `compile_error` | — | `ambiguous` | — | — | `tyerr_ambiguous_append.elm` |
| 118 | `tyerr_numstr` | `compile_error` | — | `unify number with String` | — | — | `tyerr_numstr.elm` |
| 119 | `tyerr_arity` | `compile_error` | — | `apply non-function` | — | — | `tyerr_arity.elm` |
| 120 | `tyerr_remove_absent` | `compile_error` | — | `does not have field` | — | — | `tyerr_remove_absent.elm` |
| 121 | `rowgadt_select` | `compile_clean` | — | — | — | — | `rowgadt_select.elm` |
| 122 | `rowgadt_setx` | `compile_clean` | — | — | — | — | `rowgadt_setx.elm` |
| 123 | `rowgadt_absentfield` | `compile_error` | — | `is rigid` | — | — | `rowgadt_absentfield.elm` |
| 124 | `rowgadt_escape` | `compile_error` | — | `record does not have field l` | — | — | `rowgadt_escape.elm` |
| 125 | `rowgadt_eval` | `run` | `main` | `[cons 1 . true]` | — | — | `rowgadt_eval.elm` |
| 126 | `rowgadt_evalbad` | `compile_error` | — | `escaping row equation` | — | — | `rowgadt_evalbad.elm` |
| 127 | `rowgadt_het` | `run` | `main` | `"hi3"` | — | — | `rowgadt_het.elm` |
| 128 | `rowgadt_noescape` | `compile_error` | — | `is rigid` | — | — | `rowgadt_noescape.elm` |
| 129 | `rowgadt_l3i` | `run` | `main` | `"3"` | — | — | `rowgadt_l3i.elm` |
| 130 | `rowgadt_l3ii` | `compile_error` | — | `cannot unify {k:a\| b} with {\| a}` | — | — | `rowgadt_l3ii.elm` |
| 131 | `rowgadt_l3iii` | `run` | `main` | `1` | — | — | `rowgadt_l3iii.elm` |
| 132 | `rowgadt_hget` | `compile_clean` | — | — | — | — | `rowgadt_hget.elm` |
| 133 | `rowgadt_hget_bare` | `compile_clean` | — | — | — | — | `rowgadt_hget_bare.elm` |
| 134 | `rowgadt_hget_escape` | `compile_error` | — | `escaping row equation` | — | — | `rowgadt_hget_escape.elm` |
| 135 | `rowgadt_hget_badhead` | `compile_error` | — | `is rigid` | — | — | `rowgadt_hget_badhead.elm` |
| 136 | `rowgadt_escape_launder` | `compile_error` | — | `escaping row equation` | — | — | `rowgadt_escape_launder.elm` |
| 137 | `rowgadt_escape_wildcard` | `compile_error` | — | `escaping row equation` | — | — | `rowgadt_escape_wildcard.elm` |
| 138 | `rowgadt_ce1_prealias` | `compile_error` | — | `escaping row equation` | — | — | `rowgadt_ce1_prealias.elm` |
| 139 | `rowgadt_shape_rebuild` | `compile_clean` | — | — | — | — | `rowgadt_shape_rebuild.elm` |
| 140 | `rowgadt_dup_rebuild` | `compile_clean` | — | — | — | — | `rowgadt_dup_rebuild.elm` |
| 141 | `rowgadt_dup_fewer` | `compile_error` | — | `cannot unify a with {x:Int\|` | — | — | `rowgadt_dup_fewer.elm` |
| 142 | `rowgadt_fsm` | `run` | `main` | `"open:42"` | — | — | `rowgadt_fsm.elm` |
| 143 | `rowgadt_fsm_bad` | `compile_error` | — | `missing field closed` | — | — | `rowgadt_fsm_bad.elm` |
| 144 | `rowgadt_fsm_narrow` | `compile_error` | — | `cannot be unified with {broken:a\| b}` | — | — | `rowgadt_fsm_narrow.elm` |
| 145 | `rowgadt_fsm_nested` | `run` | `main` | `"open:42"` | — | — | `rowgadt_fsm_nested.elm` |
| 146 | `rowgadt_fsm_nested_bad` | `compile_error` | — | `cannot be unified with {broken:a\| b}` | — | — | `rowgadt_fsm_nested_bad.elm` |
| 147 | `rowgadt_lvar` | `run` | `main` | `"(1 + x)"` | — | — | `rowgadt_lvar.elm` |
| 148 | `rowgadt_lvar_refuse` | `compile_error` | — | `is rigid` | — | — | `rowgadt_lvar_refuse.elm` |
| 149 | `labelget` | `run` | `main` | `"7:hi"` | — | — | `labelget.elm` |
| 150 | `labelname` | `stagehook` | `main` | `"x"` | `LabelGen.emit labelgen_gen` | — | `labelname.elm` |
| 151 | `labelnarrow` | `run` | `main` | `"7:42"` | — | — | `labelnarrow.elm` |
| 152 | `labelrefuse` | `compile_error` | — | `is a label variable here` | — | — | `labelrefuse.elm` |
| 153 | `labeluser_type` | `run` | `main` | `"5"` | — | — | `labeluser_type.elm` |
| 154 | `labeluser_ctor` | `run` | `main` | `"x:y"` | — | — | `labeluser_ctor.elm` |
| 155 | `adtgaps` | `compile_error` | — | `non-exhaustive case` | — | — | `adtgaps.elm` |
| 156 | `refutneg` | `compile_error` | — | `non-exhaustive case` | — | — | `refutneg.elm` |
| 157 | `refutpos` | `run` | `main` | `5` | — | — | `refutpos.elm` |
| 158 | `refutbare` | `compile_error` | — | `non-exhaustive case` | — | — | `refutbare.elm` |
| 159 | `rowgadt_ce2_barevar` | `compile_error` | — | `cannot unify Int with String` | — | — | `rowgadt_ce2_barevar.elm` |
| 160 | `rowgadt_ce2_plain` | `compile_error` | — | `cannot unify RowgadtCe2Plain.Expr with String` | — | — | `rowgadt_ce2_plain.elm` |
| 161 | `rowgadt_ce3_fieldalias` | `compile_error` | — | `type variable a is rigid` | — | — | `rowgadt_ce3_fieldalias.elm` |
| 162 | `rowgadt_ce3a_tuple` | `compile_error` | — | `infinite type` | — | — | `rowgadt_ce3a_tuple.elm` |
| 163 | `rowgadt_ce3b_prealias` | `compile_error` | — | `infinite type` | — | — | `rowgadt_ce3b_prealias.elm` |
| 164 | `rowgadt_ce3c_let` | `compile_error` | — | `infinite type` | — | — | `rowgadt_ce3c_let.elm` |
| 165 | `liftself` | `run` | `main` | `515` | — | — | `liftself.elm` |
| 166 | `liftmutual` | `run` | `main` | `42` | — | — | `liftmutual.elm` |
| 167 | `liftfirstclass` | `run` | `main` | `100` | — | — | `liftfirstclass.elm` |
| 168 | `liftshadow` | `run` | `main` | `13` | — | — | `liftshadow.elm` |
| 169 | `liftfwd` | `run` | `main` | `6` | — | — | `liftfwd.elm` |
| 170 | `liftfwdmix` | `run` | `main` | `11` | — | — | `liftfwdmix.elm` |
| 171 | `liftnested` | `run` | `main` | `1002` | — | — | `liftnested.elm` |
| 172 | `liftnestedtuple` | `run` | `main` | `1003` | — | — | `liftnestedtuple.elm` |
| 173 | `liftnestedfinal` | `run` | `main` | `1002` | — | — | `liftnestedfinal.elm` |
| 174 | `liftnestedrec` | `run` | `main` | `100` | — | — | `liftnestedrec.elm` |
| 175 | `liftdelegate` | `run` | `main` | `5` | — | — | `liftdelegate.elm` |
| 176 | `liftdelegmut` | `run` | `main` | `0` | — | — | `liftdelegmut.elm` |
| 177 | `liftprelude` | `run` | `main` | `7` | — | — | `liftprelude.elm` |
| 178 | `liftenclosing` | `run` | `main` | `100` | — | — | `liftenclosing.elm` |
| 179 | `liftseqcap` | `run` | `main` | `2` | — | — | `liftseqcap.elm` |
| 180 | `liftfwdback` | `run` | `main` | `6` | — | — | `liftfwdback.elm` |
| 181 | `liftcapconfl` | `run` | `main` | `51` | — | — | `liftcapconfl.elm` |
| 182 | `liftcapconfl2` | `run` | `main` | `51` | — | — | `liftcapconfl2.elm` |
| 183 | `liftmodfwd` | `run` | `main` | `999` | — | — | `liftmodfwd.elm` |
| 184 | `liftpreludefwd` | `run` | `main` | `2` | — | — | `liftpreludefwd.elm` |
| 185 | `liftprelfwdfn` | `run` | `main` | `1000` | — | — | `liftprelfwdfn.elm` |
| 186 | `liftstaycall` | `run` | `main` | `702` | — | — | `liftstaycall.elm` |
| 187 | `liftdisjoint` | `run` | `main` | `35` | — | — | `liftdisjoint.elm` |
| 188 | `liftvaluecycle` | `compile_error` | — | `unknown name: v` | — | — | `liftvaluecycle.elm` |
| 189 | `liftrefuse` | `compile_error` | — | `unknown name: a` | — | — | `liftrefuse.elm` |
| 190 | `liftstayfwd` | `run` | `main` | `999` | — | — | `liftstayfwd.elm` |
| 191 | `liftcycshadows` | `run` | `main` | `0` | — | — | `liftcycshadows.elm` |
| 192 | `liftrelaxleak` | `run` | `main` | `999` | — | — | `liftrelaxleak.elm` |
| 193 | `liftdisjointshadow` | `run` | `main` | `3` | — | — | `liftdisjointshadow.elm` |
| 194 | `natcalloverflow` | `natdepth` | `main` | `500500` | `1000 20000 100000` | — | `natcalloverflow.elm` |
| 195 | `intcorner` | `intproc` | `wrapmul` | `0\|0\|` | `1` | — | `intcorner.elm` |
| 196 | `intcorner` | `intproc` | `truncdiv` | `0\|-3\|` | `7` | — | `intcorner.elm` |
| 197 | `intcorner` | `intproc` | `divzero` | `1\|\|qbe-rt: division by zero: `// 0` has no i64 value` | `0` | — | `intcorner.elm` |
| 198 | `intcorner` | `intproc` | `minbyneg` | `1\|\|qbe-rt: division overflow: `INT64_MIN // -1` is 2^63, which is not an i64` | `1` | — | `intcorner.elm` |
| 199 | `intbig` | `intproc` | `maxi64` | `0\|9223372036854775807\|` | — | — | `intbig.elm` |
| 200 | `intbig` | `intproc` | `mini64` | `0\|-9223372036854775808\|` | — | — | `intbig.elm` |
| 201 | `intbig` | `intproc` | `above53` | `0\|9007199254740993\|` | — | — | `intbig.elm` |
| 202 | `intbig` | `intproc` | `bigmul` | `0\|1152921504606846975\|` | — | — | `intbig.elm` |
| 203 | `intbig` | `intproc` | `bigdiff` | `0\|1152921504606846976\|` | — | — | `intbig.elm` |
| 204 | `intbig` | `intproc` | `hexmax` | `0\|9223372036854775807\|` | — | — | `intbig.elm` |
| 205 | `intbig` | `intproc` | `patmatch` | `0\|1\|` | `9223372036854775807` | — | `intbig.elm` |
| 206 | `intbig` | `intproc` | `patmatch` | `0\|0\|` | `5` | — | `intbig.elm` |
| 207 | `inttoobigparse` | `intreject` | — | `parse error at row 16 column 5: integer literal `99999999999999999999` is out of range: this language's Int is a signed 64-bit integer` | — | — | `inttoobigparse.elm` |
| 208 | `inttoobig` | `intreject` | — | `integer literal `9223372036854775808` is out of range: it is the magnitude of INT64_MIN` | — | — | `inttoobig.elm` |
| 209 | `inttoobighex` | `intreject` | — | `integer literal `9223372036854775808` is out of range: it is the magnitude of INT64_MIN` | — | — | `inttoobighex.elm` |
| 210 | `boxfloat` | `intproc` | `boxadd` | `0\|1152921504606847000.0\|` | — | — | `boxfloat.elm` |
| 211 | `boxfloat` | `intproc` | `boxaddrev` | `0\|1152921504606847000.0\|` | — | — | `boxfloat.elm` |
| 212 | `boxfloat` | `intproc` | `boxbigsum` | `0\|11152921504606847000.0\|` | — | — | `boxfloat.elm` |
| 213 | `boxfloat` | `intproc` | `boxaddint` | `0\|2305843009213693953\|` | — | — | `boxfloat.elm` |
| 214 | `boxfloat` | `intproc` | `boxnegint` | `0\|-2305843009213693952\|` | — | — | `boxfloat.elm` |
| 215 | `boxfloat` | `intproc` | `boxnegbox` | `0\|-2305843009213693954\|` | — | — | `boxfloat.elm` |
| 216 | `cmpfast` | `intproc` | `ltfix` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 217 | `cmpfast` | `intproc` | `lefix` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 218 | `cmpfast` | `intproc` | `gtfix` | `0\|0\|` | `1` | — | `cmpfast.elm` |
| 219 | `cmpfast` | `intproc` | `gefix` | `0\|0\|` | `1` | — | `cmpfast.elm` |
| 220 | `cmpfast` | `intproc` | `boolgt` | `0\|false\|` | `1` | — | `cmpfast.elm` |
| 221 | `cmpfast` | `intproc` | `ltfloat` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 222 | `cmpfast` | `intproc` | `boxedlt` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 223 | `cmpfast` | `intproc` | `boxfix` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 224 | `cmpfast` | `intproc` | `nanlt` | `0\|0\|` | `1` | — | `cmpfast.elm` |
| 225 | `cmpfast` | `intproc` | `nanle` | `0\|0\|` | `1` | — | `cmpfast.elm` |
| 226 | `cmpfast` | `intproc` | `inflt` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 227 | `cmpfast` | `intproc` | `infge` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 228 | `s4w` | `intproc` | `main` | `0\|11111110110101\|` | `3` | — | `s4w.elm` |
| 229 | `s4w` | `intproc` | `bigLt` | `0\|true\|` | `1152921504606846976` | — | `s4w.elm` |
| 230 | `s4w` | `intproc` | `bigEq` | `0\|true\|` | `1152921504606846976` | — | `s4w.elm` |
| 231 | `s4w` | `intproc` | `bigEq2` | `0\|true\|` | `1152921504606846976 1152921504606846976` | — | `s4w.elm` |
| 232 | `s4w` | `intproc` | `bigGe` | `0\|true\|` | `1152921504606846976` | — | `s4w.elm` |
| 233 | `s4w` | `intproc` | `negBig` | `0\|true\|` | `-1152921504606846977` | — | `s4w.elm` |
| 234 | `s4w` | `intproc` | `wrapCmp` | `0\|false\|` | `9223372036854775807` | — | `s4w.elm` |
| 235 | `s4w` | `intproc` | `regDiv` | `0\|-3\|` | `0` | — | `s4w.elm` |
| 236 | `s4w` | `intproc` | `regMod` | `0\|1\|` | `0` | — | `s4w.elm` |
| 237 | `s4w` | `intproc` | `regNegDiv` | `0\|-3\|` | `0` | — | `s4w.elm` |
| 238 | `s4w` | `intproc` | `addp` | `0\|8\|` | `3 5` | — | `s4w.elm` |
| 239 | `s4w` | `intproc` | `addp` | `0\|-1\|` | `-4 3` | — | `s4w.elm` |
| 240 | `s4w` | `intproc` | `subp` | `0\|-2\|` | `3 5` | — | `s4w.elm` |
| 241 | `s4w` | `intproc` | `subp` | `0\|-1\|` | `-4 -3` | — | `s4w.elm` |
| 242 | `s4w` | `intproc` | `mulp` | `0\|42\|` | `6 7` | — | `s4w.elm` |
| 243 | `s4w` | `intproc` | `mulp` | `0\|-12\|` | `-3 4` | — | `s4w.elm` |
| 244 | `s4w` | `intproc` | `chain3` | `0\|6\|` | `1 2 3` | — | `s4w.elm` |
| 245 | `s4w` | `intproc` | `mixed` | `0\|15\|` | `2 3 4 1` | — | `s4w.elm` |
| 246 | `s4w` | `intproc` | `letTwice` | `0\|14\|` | `3 4` | — | `s4w.elm` |
| 247 | `s4w` | `intproc` | `letCall` | `0\|21\|` | `3 4` | — | `s4w.elm` |
| 248 | `s4w` | `intproc` | `letList` | `0\|14\|` | `3 4` | — | `s4w.elm` |
| 249 | `s4w` | `intproc` | `letCapture` | `0\|7\|` | `3 4` | — | `s4w.elm` |
| 250 | `s4w` | `intproc` | `letCase` | `0\|10\|` | `1 0` | — | `s4w.elm` |
| 251 | `s4w` | `intproc` | `letCase` | `0\|20\|` | `2 0` | — | `s4w.elm` |
| 252 | `s4w` | `intproc` | `appArm` | `0\|14\|` | `3 4` | — | `s4w.elm` |
| 253 | `s4w` | `intproc` | `appCtl` | `0\|7\|` | `3 4` | — | `s4w.elm` |
| 254 | `s4w` | `intproc` | `ovAdd` | `0\|1152921504606846976\|` | `1152921504606846975` | — | `s4w.elm` |
| 255 | `s4w` | `intproc` | `ovMul` | `0\|4611686018427387900\|` | `1152921504606846975` | — | `s4w.elm` |
| 256 | `s4w` | `intproc` | `ovSub` | `0\|-1152921504606846977\|` | `-1152921504606846976` | — | `s4w.elm` |
| 257 | `s4w` | `intproc` | `ovMax` | `0\|-9223372036854775808\|` | `9223372036854775807` | — | `s4w.elm` |
| 258 | `s4w` | `intproc` | `ovCell` | `0\|1152921504606846975\|` | `1152921504606846976` | — | `s4w.elm` |
| 259 | `s4w` | `intproc` | `ovRound` | `0\|1152921504606846975\|` | `1152921504606846975` | — | `s4w.elm` |
| 260 | `s4w` | `intproc` | `wrapAddCmp` | `0\|true\|` | `9223372036854775807` | — | `s4w.elm` |
| 261 | `intpow` | `intproc` | `powsmall` | `0\|1024\|` | — | — | `intpow.elm` |
| 262 | `intpow` | `intproc` | `powzero` | `0\|1\|` | — | — | `intpow.elm` |
| 263 | `intpow` | `intproc` | `powwrap` | `0\|0\|` | — | — | `intpow.elm` |
| 264 | `intpow` | `intproc` | `powbig` | `0\|4052555153018976267\|` | — | — | `intpow.elm` |
| 265 | `intpow` | `intproc` | `powneg` | `1\|\|qbe-rt: negative exponent: `^` requires an exponent >= 0` | `1` | — | `intpow.elm` |
| 266 | `floatkernel` | `intproc` | `sqrtt` | `0\|1.5\|` | — | — | `floatkernel.elm` |
| 267 | `floatkernel` | `intproc` | `sqrttwo` | `0\|1.4142135623730951\|` | — | — | `floatkernel.elm` |
| 268 | `floatkernel` | `intproc` | `logbasetwo` | `0\|10.0\|` | — | — | `floatkernel.elm` |
| 269 | `floatkernel` | `intproc` | `logbasten` | `0\|2.9999999999999996\|` | — | — | `floatkernel.elm` |
| 270 | `floatkernel` | `intproc` | `logbasee` | `0\|1.6094379124341003\|` | — | — | `floatkernel.elm` |
| 271 | `floatkernel` | `intproc` | `sint` | `0\|0.8414709848078965\|` | — | — | `floatkernel.elm` |
| 272 | `floatkernel` | `intproc` | `cost` | `0\|0.5403023058681398\|` | — | — | `floatkernel.elm` |
| 273 | `floatkernel` | `intproc` | `tant` | `0\|1.5574077246549023\|` | — | — | `floatkernel.elm` |
| 274 | `floatkernel` | `intproc` | `asint` | `0\|0.5235987755982989\|` | — | — | `floatkernel.elm` |
| 275 | `floatkernel` | `intproc` | `acost` | `0\|1.0471975511965979\|` | — | — | `floatkernel.elm` |
| 276 | `floatkernel` | `intproc` | `atant` | `0\|0.7853981633974483\|` | — | — | `floatkernel.elm` |
| 277 | `floatkernel` | `intproc` | `atan2t` | `0\|0.4636476090008061\|` | — | — | `floatkernel.elm` |
| 278 | `floatkernel` | `intproc` | `et` | `0\|2.718281828459045\|` | — | — | `floatkernel.elm` |
| 279 | `floatkernel` | `intproc` | `pit` | `0\|3.141592653589793\|` | — | — | `floatkernel.elm` |
| 280 | `floatkernel` | `intproc` | `degreet` | `0\|3.141592653589793\|` | — | — | `floatkernel.elm` |
| 281 | `floatkernel` | `intproc` | `degreet60` | `0\|1.0471975511965976\|` | — | — | `floatkernel.elm` |
| 282 | `floatkernel` | `intproc` | `radianst` | `0\|1.0\|` | — | — | `floatkernel.elm` |
| 283 | `floatkernel` | `intproc` | `turnst` | `0\|3.141592653589793\|` | — | — | `floatkernel.elm` |
| 284 | `floatkernel` | `intproc` | `roundt` | `0\|3\|` | — | — | `floatkernel.elm` |
| 285 | `floatkernel` | `intproc` | `roundneg` | `0\|-2\|` | — | — | `floatkernel.elm` |
| 286 | `floatkernel` | `intproc` | `roundez` | `0\|0\|` | — | — | `floatkernel.elm` |
| 287 | `floatkernel` | `intproc` | `roundhalf` | `0\|0\|` | — | — | `floatkernel.elm` |
| 288 | `floatkernel` | `intproc` | `floort` | `0\|2\|` | — | — | `floatkernel.elm` |
| 289 | `floatkernel` | `intproc` | `floorneg` | `0\|-3\|` | — | — | `floatkernel.elm` |
| 290 | `floatkernel` | `intproc` | `ceilt` | `0\|3\|` | — | — | `floatkernel.elm` |
| 291 | `floatkernel` | `intproc` | `ceilneg` | `0\|-2\|` | — | — | `floatkernel.elm` |
| 292 | `floatkernel` | `intproc` | `trunct` | `0\|2\|` | — | — | `floatkernel.elm` |
| 293 | `floatkernel` | `intproc` | `truncneg` | `0\|-2\|` | — | — | `floatkernel.elm` |
| 294 | `floatkernel` | `intproc` | `isnansq` | `0\|1\|` | — | — | `floatkernel.elm` |
| 295 | `floatkernel` | `intproc` | `isnanplain` | `0\|0\|` | — | — | `floatkernel.elm` |
| 296 | `floatkernel` | `intproc` | `isnannull` | `0\|1\|` | — | — | `floatkernel.elm` |
| 297 | `floatkernel` | `intproc` | `isinft` | `0\|1\|` | — | — | `floatkernel.elm` |
| 298 | `floatkernel` | `intproc` | `isinfplain` | `0\|0\|` | — | — | `floatkernel.elm` |
| 299 | `floatkernel` | `intproc` | `roundnan` | `1\|\|qbe-rt: round: NaN or Infinity has no Int value` | — | — | `floatkernel.elm` |
| 300 | `floatkernel` | `intproc` | `floorinf` | `1\|\|qbe-rt: floor: NaN or Infinity has no Int value` | — | — | `floatkernel.elm` |
| 301 | `floatkernel` | `intproc` | `ceilinf` | `1\|\|qbe-rt: ceiling: NaN or Infinity has no Int value` | — | — | `floatkernel.elm` |
| 302 | `floatkernel` | `intproc` | `truncinf` | `1\|\|qbe-rt: truncate: NaN or Infinity has no Int value` | — | — | `floatkernel.elm` |
| 303 | `letstar` | `letrow` | `main` | `42` | — | — | `letstar.elm` |
| 304 | `letstar` | `letrow` | `andplus` | `42` | — | — | `letstar.elm` |
| 305 | `letstar` | `letrow` | `shortcircuit` | `-1` | — | — | `letstar.elm` |
| 306 | `letstar_res` | `letrow` | `main` | `42` | — | — | `letstar_res.elm` |
| 307 | `letstar_res` | `letrow` | `andplus` | `42` | — | — | `letstar_res.elm` |
| 308 | `letstar_res` | `letrow` | `shortcircuit` | `-1` | — | — | `letstar_res.elm` |
| 309 | `letstar_nobind` | `intreject` | — | `type error at 11:5: unknown name: andThen` | — | — | `letstar_nobind.elm` |
| 310 | `letstar_mixed` | `intreject` | — | `cannot unify Prelude.Maybe number with Prelude.Result` | — | — | `letstar_mixed.elm` |
| 311 | `letstar_ambig` | `intreject` | — | `is imported via `exposing` from two different modules: Maybe and Result` | — | — | `letstar_ambig.elm` |
| 312 | `letstar_three` | `intreject` | — | ``let+` takes exactly two bindings` | — | — | `letstar_three.elm` |
| 313 | `stageemit` | `stagerow` | `main` | `"hello, world!"` | — | — | `stageemit.elm` |
| 314 | `stagegen` | `stagerow` | `main` | `"module StageEmit exposing (main)\n\nmain : String\nmain = "hello, world!"\n"` | — | — | `stagegen.elm` |
| 315 | `stagewords` | `stagerow` | `main` | `"dot.sep 2 and bob"` | — | — | `stagewords.elm` |
| 316 | `stagewords` | `stagerow` | `blank` | `""` | — | — | `stagewords.elm` |
| 317 | `stageemit` | `stagesame` | — | `stagegen.module` | — | — | `stageemit.elm` |
| 318 | `stagenoq` | `intreject` | — | `a splice `.~e.` is only valid inside a quote` | — | — | `stagenoq.elm` |
| 319 | `stageopen` | `intreject` | — | `unterminated quote: the template must be closed with `>.`` | — | — | `stageopen.elm` |
| 320 | `stagensp` | `stagereject` | — | `cannot unify number with String` | — | — | `stagensp.elm` |
| 321 | `typedquote_clean` | `stagerow` | `main` | `"40 + 2"` | — | — | `typedquote_clean.elm` |
| 322 | `typedquote_mini` | `stagerow` | `main` | `"(n) + ((n) + (n))"` | — | — | `typedquote_mini.elm` |
| 323 | `typedquote_residual` | `stagerow` | `main` | `"(1) + ((2) + (3))"` | — | — | `typedquote_residual.elm` |
| 324 | `typedquote_escape` | `stagereject` | — | `CodeResult tier_R` | — | — | `typedquote_escape.elm` |
| 325 | `typedquote_badbody` | `stagereject` | — | `cannot unify number with String` | — | — | `typedquote_badbody.elm` |
| 326 | `typedquote_badsplice` | `stagereject` | — | `cannot unify number with Code` | — | — | `typedquote_badsplice.elm` |
| 327 | `typedquote_notstring` | `stagereject` | — | `cannot unify Code {} Int with String` | — | — | `typedquote_notstring.elm` |
| 328 | `typedquote_binder_unchecked` | `stagereject` | — | `cannot unify a -> number with Int` | — | — | `typedquote_binder_unchecked.elm` |
| 329 | `typedquote_openrender` | `stagereject` | — | `open code cannot be rendered: bind x first` | — | — | `typedquote_openrender.elm` |
| 330 | `typedquote_labelref_rigid` | `stagereject` | — | `a label reference needs its label in the code` | — | — | `typedquote_labelref_rigid.elm` |
| 331 | `typedquote_binder_wronglabel` | `stagereject` | — | `a label binder must name a label the code` | — | — | `typedquote_binder_wronglabel.elm` |
| 332 | `typedquote_binder_dup` | `stagereject` | — | `a label binder must name a label the code` | — | — | `typedquote_binder_dup.elm` |
| 333 | `typedquote_binder_open` | `stagereject` | — | `open code cannot be rendered: bind y first` | — | — | `typedquote_binder_open.elm` |
| 334 | `typedquote_binder_escape` | `stagereject` | — | `escaping row equation` | — | — | `typedquote_binder_escape.elm` |
| 335 | `typedquote_binder_branch` | `stagereject` | — | `escaping row equation` | — | — | `typedquote_binder_branch.elm` |
| 336 | `typedquote_binder_badname` | `stagereject` | — | `a label binder` | — | — | `typedquote_binder_badname.elm` |
| 337 | `typedquote_binder_ok` | `stagerow` | `main` | `"(\\x -> x + 1)"` | — | — | `typedquote_binder_ok.elm` |
| 338 | `typedquote_ref_merge` | `stagerow` | `main` | `"(\\x -> (\\y -> x + y))"` | — | — | `typedquote_ref_merge.elm` |
| 339 | `typedquote_binder_alias` | `stagerow` | `main` | `"(\\q -> q)"` | — | — | `typedquote_binder_alias.elm` |
| 340 | `d3row` | `d3row` | `main` | `15` | — | — | `d3row.elm` |
| 341 | `labelenvget` | `labelenvget` | `main` | `"52"` | — | — | `labelenvget.elm` |
| 342 | `labelenv_noeq` | `intreject` | — | `is rigid (from the signature) and cannot be unified with {a:b\| c}` | — | — | `labelenv_noeq.elm` |
| 343 | `labelenv_absorb` | `intreject` | — | `cannot be unified with {a:Int\| b}` | — | — | `labelenv_absorb.elm` |
| 344 | `labelenv_leak` | `intreject` | — | `cannot be unified with {a:Int\| b}` | — | — | `labelenv_leak.elm` |
| 345 | `labelenv_wildcard` | `intreject` | — | `cannot be unified with {a:Int\| b}` | — | — | `labelenv_wildcard.elm` |
| 346 | `labelenv_twolabels` | `intreject` | — | `cannot be unified with {a:Int\| b}` | — | — | `labelenv_twolabels.elm` |
| 347 | `labelenv_krow` | `intreject` | — | `cannot be unified with {y:Int\| a}` | — | — | `labelenv_krow.elm` |
| 348 | `labelenv_quote` | `stagereject` | — | `CodeResult tier_R` | — | — | `labelenv_quote.elm` |
| 349 | `rank2_id` | `rank2_id` | `main` | `"1\|x"` | — | — | `rank2_id.elm` |
| 350 | `rank2_spec` | `rank2_spec` | `main` | `"1\|x"` | — | — | `rank2_spec.elm` |
| 351 | `rank2_nested` | `rank2_nested` | `main` | `2` | — | — | `rank2_nested.elm` |
| 352 | `rank2_rigid_neg` | `elmerr` | — | `cannot unify number with a` | — | — | `rank2_rigid_neg.elm` |
| 353 | `rank2_branch_neg` | `elmerr` | — | `is rigid (from the signature) and cannot be unified with {x:a\| b}` | — | — | `rank2_branch_neg.elm` |
| 354 | `rank2_escape_neg` | `elmerr` | — | `the polymorphic argument's type variable escapes its argument` | — | — | `rank2_escape_neg.elm` |
| 355 | `rank2_posrefuse` | `elmerr` | — | `a `type` binder is allowed only in a function's argument position` | — | — | `rank2_posrefuse.elm` |
| 356 | `rank2_shadow` | `elmerr` | — | `a nested `type` binder may not reuse a name that is used elsewhere in the same annotation (no shadowing)` | — | — | `rank2_shadow.elm` |
| 357 | `rank2_alpha` | `rank2_alpha` | `main` | `1` | — | — | `rank2_alpha.elm` |
| 358 | `rank2_aliasfield` | `elmerr` | — | `a `type` binder is allowed only in a function's argument position` | — | — | `rank2_aliasfield.elm` |
| 359 | `rank2_handler` | `rank2_handler` | `main` | `"/sum=(1 + 2)=>3;/greet=(<hi> ++ <!>)=>hi!;"` | — | — | `Handler.elm` |
| 360 | `rank2_flagship` | `rank2_flagship` | `main` | `"(1 + 2)\|(if (1 < 2) then 10 else 20)\|((1 + 2) < 4)\|(\\x -> (x + 3))"` | — | — | `StagedRank2.elm` |
| 361 | `rank2_openbinder_neg` | `elmerr` | — | `open code cannot be rendered: bind x first` | — | — | `rank2_openbinder_neg.elm` |
| 362 | `rank2_render_name` | `rank2_render_name` | `main` | `"2;1;0\|<hi>"` | — | — | `rank2_render_name.elm` |
| 363 | `letgen_rigid_launder` | `intreject` | — | `cannot unify number with a` | — | — | `letgen_rigid_launder.elm` |
| 364 | `letgen_alias_launder` | `intreject` | — | `cannot unify Int with String` | — | — | `letgen_alias_launder.elm` |
| 365 | `stagehook_main` | `stagehook` | `main` | `"20:30:0"` | `StageHookGen.emit stagehook_gen` | — | `stagehook_main.elm` |
| 366 | `stagehook_main` | `stagehooktwin` | `main` | `"20:30:0"` | — | — | `stagehook_main.elm` |
| 367 | `stagehook_main` | `stagetext` | `main` | `stagehookspec` | `StageHookGen.emit stagehook_gen` | — | `stagehook_main.elm` |
| 368 | `stagehook_main` | `stagedet` | `main` | `stagehookspec` | `StageHookGen.emit stagehook_gen` | — | `stagehook_main.elm` |
| 369 | `stagehook_bad` | `stagerefuse` | — | `type error at 4:1: cannot unify String with Int` | — | — | `stagehook_bad.elm` |
| 370 | `stagehook_nomod` | `stagerefuse` | — | `declares no `module <Name>` header` | — | — | `stagehook_nomod.elm` |
| 371 | `m1_stage` | `stagetypes` | `main` | `m1_stage` | `StageHookGen.emit stagehook_gen` | — | `m1_stage.elm` |
| 372 | `stagedinterp_main` | `stagedinterp` | `main` | `"3:10:7:104:9:true:512256000"` | — | — | `StagedMain.elm` |
| 373 | `stagedinterp_main` | `stagedinterptwin` | `main` | `"3:10:7:104:9:true:512256000"` | — | — | `StagedTwin.elm` |
| 374 | `stagedinterp_main` | `stagedinterpdet` | `main` | `StagedEmit` | — | — | `StagedMain.elm` |
| 375 | `stagedinterp_main` | `stageinterptext` | `main` | `StagedEmit` | `StagedEmit stagedinterp.module` | — | `StagedMain.elm` |
| 376 | `stagedtyped_main` | `stagedtyped` | `main` | `"3:10:7:104:9:true:512256000"` | — | — | `StagedTypedMain.elm` |
| 377 | `stagedtyped_main` | `stagedtypedtext` | `main` | `StagedTypedEmit` | `text StagedTypedEmit stagedtyped.module` | — | `StagedTypedMain.elm` |
| 378 | `stagedtyped_main` | `stagedtypeddet` | `main` | `StagedTypedEmit` | `det StagedTypedEmit` | — | `StagedTypedMain.elm` |
| 379 | `stagedtyped_oracle` | `stagedtypedoracle` | `main` | `"p1=ok:p2=ok:pb=ok:p3=ok:p4=ok:p5=ok:bench=ok"` | — | — | `StagedTypedOracle.elm` |
| 380 | `stagedtyped_open` | `stagedtypedopen` | — | `code cannot be rendered: bind x first` | `open code cannot be rendered: bind x first` | — | `StagedTypedMain.elm` |
| 381 | `links_main` | `linkstab` | `main` | `"/user/42\|user=/user/42=>42;search=/search/q/cat=>cat;"` | — | — | `LinksMain.elm` |
| 382 | `links_emit_text` | `linkstab` | `main` | `main` | `text LinksEmit links_emit.module` | — | `LinksMain.elm` |
| 383 | `links_det` | `linkstab` | `main` | `main` | `det LinksEmit` | — | `LinksMain.elm` |
| 384 | `links_oracle` | `linkstab` | `main` | `"user=ok:search=ok:link=ok"` | — | — | `LinksOracle.elm` |
| 385 | `links_mismatch` | `linkstab` | `main` | — | `refuse missing field user` | — | `links_mismatch.elm` |
| 386 | `links_notlist` | `linkstab` | `main` | — | `refuse cannot unify number with` | — | `links_notlist.elm` |
| 387 | `links_dup` | `linkstab` | `main` | — | `refuse a record field label must be defined once: `user` is defined twice` | — | `links_dup.elm` |
| 388 | `links_openrender` | `stagereject` | — | `open code cannot be rendered: bind n first` | — | — | `links_openrender.elm` |
| 389 | `links_rigid` | `stagereject` | — | `type variable a is rigid (from the signature) and cannot be unified with String` | — | — | `links_rigid.elm` |
| 390 | `router_app` | `routerstab` | `main` | `"user 42\|index\|2"` | `app` | — | `App.elm` |
| 391 | `router_types` | `routerstab` | `main` | `router_types` | `types` | — | `App.elm` |
| 392 | `router_main` | `routerstab` | `main` | `"user 42\|404\|user 42"` | `main` | — | `App.elm` |
| 393 | `router_emit_text` | `routerstab` | `main` | `main` | `text RouterEmit router_emit.module` | — | `App.elm` |
| 394 | `letstar` | `expandrow` | — | `expected/letstar.txt` | — | — | `letstar.elm` |
| 395 | `argument` | `expandrow` | — | `expected/argument.txt` | — | — | `argument.elm` |
| 396 | `nesting` | `expandrow` | — | `expected/nesting.txt` | — | — | `nesting.elm` |
| 397 | `letplus` | `expandrow` | — | `expected/letplus.txt` | — | — | `letplus.elm` |
| 398 | `quotes` | `expandrow` | — | `expected/quotes.txt` | — | — | `quotes.elm` |
| 399 | `noedits` | `expandrow` | — | `expected/noedits.txt` | — | — | `noedits.elm` |
| 400 | `hole_synth_adt` | `holerow` | `main` | `"red"` | — | — | `hole_synth_adt.elm` |
| 401 | `hole_synth_record` | `holerow` | `main` | `"\|0"` | — | — | `hole_synth_record.elm` |
| 402 | `hole_synth_fun` | `holerow` | `main` | `0` | — | — | `hole_synth_fun.elm` |
| 403 | `hole_synth_deep` | `holerow` | `main` | `"0\|0"` | — | — | `hole_synth_deep.elm` |
| 404 | `hole_synth_value` | `holerow` | `main` | `0` | — | — | `hole_synth_value.elm` |
| 405 | `hole_unchecked` | `elmerr` | — | `cannot synthesize a term for a hole whose type is not determined by its context` | — | — | `hole_unchecked.elm` |
| 406 | `hole_undetermined` | `elmerr` | — | `cannot synthesize a term for a hole whose type is not determined by its context` | — | — | `hole_undetermined.elm` |
| 407 | `hole_rigid` | `elmerr` | — | `cannot synthesize a term at the rigid type variable` | — | — | `hole_rigid.elm` |
| 408 | `hole_toodeep` | `elmerr` | — | `cannot synthesize a term of type HoleToodeep.L1 after depth 3 - candidates tried: MkL1/1` | — | — | `hole_toodeep.elm` |
| 409 | `hole_never` | `elmerr` | — | `cannot synthesize a term of type Never after depth 3 - candidates tried: (none)` | — | — | `hole_never.elm` |
| 410 | `hole_quote` | `stagereject` | — | `a synthesis hole inside a quote is not supported yet (holesynth U2)` | — | — | `hole_quote.elm` |
| 411 | `m1_handler` | `holerow` | `main` | `"x"` | — | — | `m1_handler.elm` |
| 412 | `m1_multifield` | `holerow` | `main` | `"ab"` | — | — | `m1_multifield.elm` |
| 413 | `m1_nested` | `holerow` | `main` | `"deep"` | — | — | `m1_nested.elm` |
| 414 | `m1_undetermined` | `elmerr` | — | `an annotation hole `_` is not determined by its definition's demands` | — | — | `m1_undetermined.elm` |
| 415 | `m1_rigid` | `elmerr` | — | `an annotation hole `_` cannot be closed over a shape containing a rigid type variable` | — | — | `m1_rigid.elm` |
| 416 | `m1_nonrow` | `elmerr` | — | `an annotation hole `_` was constrained to a type that is not a record row` | — | — | `m1_nonrow.elm` |
| 417 | `m1_twohole` | `elmerr` | — | `two annotation holes `_` would share a row; the interaction is refused` | — | — | `m1_twohole.elm` |
| 418 | `m1_conflicting` | `elmerr` | — | `cannot unify Int with String` | — | — | `m1_conflicting.elm` |
| 419 | `m1_extra_field` | `elmerr` | — | `missing field extra` | — | — | `m1_extra_field.elm` |
| 420 | `m1_unchecked` | `elmerr` | — | `an annotation hole `_` is not closed yet (M1 U2)` | — | — | `m1_unchecked.elm` |
| 421 | `dupfield` | `elmerr` | — | `a record field label must be defined once: `user` is defined twice` | — | — | `dupfield.elm` |
| 422 | `dupinsert` | `elmerr` | — | `a record field label must be defined once: `x` is defined twice` | — | — | `dupinsert.elm` |
| 423 | `adtcase` | `jsrun` | `main` | `13` | — | — | `adtcase.elm` |
| 424 | `adteval` | `jsrun` | `main` | `20` | — | — | `adteval.elm` |
| 425 | `appendres` | `jsrun` | `main` | `5` | — | — | `appendres.elm` |
| 426 | `applytwice` | `jsrun` | `main` | `12` | — | — | `applytwice.elm` |
| 427 | `arraybasic` | `jsrun` | `main` | `20799` | — | — | `arraybasic.elm` |
| 428 | `arraystress` | `jsrun` | `main` | `7947531` | — | — | `arraystress.elm` |
| 429 | `biglist` | `jsrun` | `main` | `2003000` | — | — | `biglist.elm` |
| 430 | `bitwise` | `jsrun` | `main` | `446` | — | — | `bitwise.elm` |
| 431 | `boolcase` | `jsrun` | `main` | `0` | — | — | `boolcase.elm` |
| 432 | `closure` | `jsrun` | `main` | `8` | — | — | `closure.elm` |
| 433 | `cmporder` | `jsrun` | `main` | `"LT GT EQ LT EQ LT GT EQ LT EQ LT EQ GT LT EQ LT LT EQ"` | — | — | `cmporder.elm` |
| 434 | `const` | `jsrun` | `answer` | `42` | — | — | `const.elm` |
| 435 | `countcase` | `jsrun` | `main` | `0` | — | — | `countcase.elm` |
| 436 | `crossref` | `jsrun` | `main` | `42` | — | — | `crossref.elm` |
| 437 | `curry` | `jsrun` | `main` | `3` | — | — | `curry.elm` |
| 438 | `d3row` | `jsrun` | `main` | `15` | — | — | `d3row.elm` |
| 439 | `dictbasic` | `jsrun` | `main` | `-1956` | — | — | `dictbasic.elm` |
| 440 | `dictstress` | `jsrun` | `main` | `1533354` | — | — | `dictstress.elm` |
| 441 | `div` | `jsrun` | `main` | `14` | — | — | `div.elm` |
| 442 | `eqlist` | `jsrun` | `main` | `true` | — | — | `eqlist.elm` |
| 443 | `extrec` | `jsrun` | `main` | `29` | — | — | `extrec.elm` |
| 444 | `floatcmp` | `jsrun` | `main` | `true` | — | — | `floatcmp.elm` |
| 445 | `floatdiv` | `jsrun` | `main` | `3.5` | — | — | `floatdiv.elm` |
| 446 | `floatineq` | `jsrun` | `main` | `true` | — | — | `floatineq.elm` |
| 447 | `floatmix` | `jsrun` | `main` | `3.5` | — | — | `floatmix.elm` |
| 448 | `floatpartial` | `jsrun` | `main` | `3.5` | — | — | `floatpartial.elm` |
| 449 | `hole_synth_adt` | `jsrun` | `main` | `"red"` | — | — | `hole_synth_adt.elm` |
| 450 | `hole_synth_deep` | `jsrun` | `main` | `"0\|0"` | — | — | `hole_synth_deep.elm` |
| 451 | `hole_synth_fun` | `jsrun` | `main` | `0` | — | — | `hole_synth_fun.elm` |
| 452 | `hole_synth_record` | `jsrun` | `main` | `"\|0"` | — | — | `hole_synth_record.elm` |
| 453 | `hole_synth_value` | `jsrun` | `main` | `0` | — | — | `hole_synth_value.elm` |
| 454 | `insrec` | `jsrun` | `main` | `105` | — | — | `insrec.elm` |
| 455 | `labelnarrow` | `jsrun` | `main` | `"7:42"` | — | — | `labelnarrow.elm` |
| 456 | `labeluser_ctor` | `jsrun` | `main` | `"x:y"` | — | — | `labeluser_ctor.elm` |
| 457 | `labeluser_type` | `jsrun` | `main` | `"5"` | — | — | `labeluser_type.elm` |
| 458 | `letcase` | `jsrun` | `main` | `4` | — | — | `letcase.elm` |
| 459 | `letclosure` | `jsrun` | `main` | `18` | — | — | `letclosure.elm` |
| 460 | `letdeeprec` | `jsrun` | `main` | `20000` | — | — | `letdeeprec.elm` |
| 461 | `letread` | `jsrun` | `main` | `-1` | — | — | `letread.elm` |
| 462 | `letstar` | `jsrun` | `andplus` | `42` | — | — | `letstar.elm` |
| 463 | `letstar` | `jsrun` | `main` | `42` | — | — | `letstar.elm` |
| 464 | `letstar` | `jsrun` | `shortcircuit` | `-1` | — | — | `letstar.elm` |
| 465 | `letstar_res` | `jsrun` | `andplus` | `42` | — | — | `letstar_res.elm` |
| 466 | `letstar_res` | `jsrun` | `main` | `42` | — | — | `letstar_res.elm` |
| 467 | `letstar_res` | `jsrun` | `shortcircuit` | `-1` | — | — | `letstar_res.elm` |
| 468 | `lexselftail` | `jsrun` | `main` | `500500` | — | — | `lexselftail.elm` |
| 469 | `liftcapconfl` | `jsrun` | `main` | `51` | — | — | `liftcapconfl.elm` |
| 470 | `liftcapconfl2` | `jsrun` | `main` | `51` | — | — | `liftcapconfl2.elm` |
| 471 | `liftcycshadows` | `jsrun` | `main` | `0` | — | — | `liftcycshadows.elm` |
| 472 | `liftdelegate` | `jsrun` | `main` | `5` | — | — | `liftdelegate.elm` |
| 473 | `liftdelegmut` | `jsrun` | `main` | `0` | — | — | `liftdelegmut.elm` |
| 474 | `liftdisjoint` | `jsrun` | `main` | `35` | — | — | `liftdisjoint.elm` |
| 475 | `liftdisjointshadow` | `jsrun` | `main` | `3` | — | — | `liftdisjointshadow.elm` |
| 476 | `liftenclosing` | `jsrun` | `main` | `100` | — | — | `liftenclosing.elm` |
| 477 | `liftfirstclass` | `jsrun` | `main` | `100` | — | — | `liftfirstclass.elm` |
| 478 | `liftfwd` | `jsrun` | `main` | `6` | — | — | `liftfwd.elm` |
| 479 | `liftfwdback` | `jsrun` | `main` | `6` | — | — | `liftfwdback.elm` |
| 480 | `liftfwdmix` | `jsrun` | `main` | `11` | — | — | `liftfwdmix.elm` |
| 481 | `liftmodfwd` | `jsrun` | `main` | `999` | — | — | `liftmodfwd.elm` |
| 482 | `liftmutual` | `jsrun` | `main` | `42` | — | — | `liftmutual.elm` |
| 483 | `liftnested` | `jsrun` | `main` | `1002` | — | — | `liftnested.elm` |
| 484 | `liftnestedfinal` | `jsrun` | `main` | `1002` | — | — | `liftnestedfinal.elm` |
| 485 | `liftnestedrec` | `jsrun` | `main` | `100` | — | — | `liftnestedrec.elm` |
| 486 | `liftnestedtuple` | `jsrun` | `main` | `1003` | — | — | `liftnestedtuple.elm` |
| 487 | `liftprelfwdfn` | `jsrun` | `main` | `1000` | — | — | `liftprelfwdfn.elm` |
| 488 | `liftprelude` | `jsrun` | `main` | `7` | — | — | `liftprelude.elm` |
| 489 | `liftpreludefwd` | `jsrun` | `main` | `2` | — | — | `liftpreludefwd.elm` |
| 490 | `liftrelaxleak` | `jsrun` | `main` | `999` | — | — | `liftrelaxleak.elm` |
| 491 | `liftself` | `jsrun` | `main` | `515` | — | — | `liftself.elm` |
| 492 | `liftseqcap` | `jsrun` | `main` | `2` | — | — | `liftseqcap.elm` |
| 493 | `liftshadow` | `jsrun` | `main` | `13` | — | — | `liftshadow.elm` |
| 494 | `liftstaycall` | `jsrun` | `main` | `702` | — | — | `liftstaycall.elm` |
| 495 | `liftstayfwd` | `jsrun` | `main` | `999` | — | — | `liftstayfwd.elm` |
| 496 | `listcase` | `jsrun` | `main` | `15` | — | — | `listcase.elm` |
| 497 | `m1_handler` | `jsrun` | `main` | `"x"` | — | — | `m1_handler.elm` |
| 498 | `m1_multifield` | `jsrun` | `main` | `"ab"` | — | — | `m1_multifield.elm` |
| 499 | `m1_nested` | `jsrun` | `main` | `"deep"` | — | — | `m1_nested.elm` |
| 500 | `mxint` | `jsrun` | `main` | `175` | — | — | `mxint.elm` |
| 501 | `mxstring` | `jsrun` | `main` | `"2:Ann, Bo\|Hi Ann!"` | — | — | `mxstring.elm` |
| 502 | `nested` | `jsrun` | `main` | `7` | — | — | `nested.elm` |
| 503 | `opvalue` | `jsrun` | `main` | `3` | — | — | `opvalue.elm` |
| 504 | `overapply` | `jsrun` | `main` | `10` | — | — | `overapply.elm` |
| 505 | `p2pad` | `jsrun` | `main` | `"11111111111111\|========================================\|    ab\|ab    "` | — | — | `p2pad.elm` |
| 506 | `partial` | `jsrun` | `main` | `8` | — | — | `partial.elm` |
| 507 | `patterns` | `jsrun` | `main` | `1151` | — | — | `patterns.elm` |
| 508 | `rank2_alpha` | `jsrun` | `main` | `1` | — | — | `rank2_alpha.elm` |
| 509 | `rank2_flagship` | `jsrun` | `main` | `"(1 + 2)\|(if (1 < 2) then 10 else 20)\|((1 + 2) < 4)\|(\\x -> (x + 3))"` | — | — | `StagedRank2.elm` |
| 510 | `rank2_handler` | `jsrun` | `main` | `"/sum=(1 + 2)=>3;/greet=(<hi> ++ <!>)=>hi!;"` | — | — | `Handler.elm` |
| 511 | `rank2_id` | `jsrun` | `main` | `"1\|x"` | — | — | `rank2_id.elm` |
| 512 | `rank2_nested` | `jsrun` | `main` | `2` | — | — | `rank2_nested.elm` |
| 513 | `rank2_render_name` | `jsrun` | `main` | `"2;1;0\|<hi>"` | — | — | `rank2_render_name.elm` |
| 514 | `rank2_spec` | `jsrun` | `main` | `"1\|x"` | — | — | `rank2_spec.elm` |
| 515 | `recalias` | `jsrun` | `main` | `33` | — | — | `recalias.elm` |
| 516 | `records` | `jsrun` | `main` | `40` | — | — | `records.elm` |
| 517 | `refutpos` | `jsrun` | `main` | `5` | — | — | `refutpos.elm` |
| 518 | `resultmaybe` | `jsrun` | `main` | `"42 7 12 N 1 0 7 N 123 O42 E 9 5 O42 E E4 77 N O8 E 1 0 O6"` | — | — | `resultmaybe.elm` |
| 519 | `rowgadt_eval` | `jsrun` | `main` | `[cons 1 . true]` | — | — | `rowgadt_eval.elm` |
| 520 | `rowgadt_fsm` | `jsrun` | `main` | `"open:42"` | — | — | `rowgadt_fsm.elm` |
| 521 | `rowgadt_fsm_nested` | `jsrun` | `main` | `"open:42"` | — | — | `rowgadt_fsm_nested.elm` |
| 522 | `rowgadt_het` | `jsrun` | `main` | `"hi3"` | — | — | `rowgadt_het.elm` |
| 523 | `rowgadt_l3i` | `jsrun` | `main` | `"3"` | — | — | `rowgadt_l3i.elm` |
| 524 | `rowgadt_l3iii` | `jsrun` | `main` | `1` | — | — | `rowgadt_l3iii.elm` |
| 525 | `rowgadt_lvar` | `jsrun` | `main` | `"(1 + x)"` | — | — | `rowgadt_lvar.elm` |
| 526 | `rowpoly` | `jsrun` | `main` | `34` | — | — | `rowpoly.elm` |
| 527 | `rtl1` | `jsrun` | `main` | `7` | — | — | `rtl1.elm` |
| 528 | `rtl2` | `jsrun` | `main` | `-7` | — | — | `rtl2.elm` |
| 529 | `scopedup` | `jsrun` | `main` | `17` | — | — | `scopedup.elm` |
| 530 | `selfqual` | `jsrun` | `main` | `42` | — | — | `selfqual.elm` |
| 531 | `setops` | `jsrun` | `main` | `168` | — | — | `setops.elm` |
| 532 | `shortcircuit` | `jsrun` | `main` | `1` | — | — | `shortcircuit.elm` |
| 533 | `stageemit` | `jsrun` | `main` | `"hello, world!"` | — | — | `stageemit.elm` |
| 534 | `strings` | `jsrun` | `main` | `"6:5:x, y, z"` | — | — | `strings.elm` |
| 535 | `subpartial` | `jsrun` | `main` | `2` | — | — | `subpartial.elm` |

---
Generated from `tests/elm-fixtures/run-elm-gate.sh`; 535 checks.
