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

**333 registered checks.** Run from the repo root, the gate prints
`PASS=333 FAIL=0` on the frozen artifact. `docs/research/osier-paper.md`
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
| 98 | `strunit` | `run` | `main` | `"111111111111111111111111111111111111111111111111111\|42.5\|2.0\|  一"` | — | — | `strunit.elm` |
| 99 | `p2pad` | `run` | `main` | `"11111111111111\|========================================\|    ab\|ab    "` | — | — | `p2pad.elm` |
| 100 | `nowunit` | `run` | `main` | `"now-ok order-ok"` | — | — | `nowunit.elm` |
| 101 | `progio` | `run_hostio` | `main` | `echo:01234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789\n"01234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789\|set\|pid-ok\|/tmp"` | — | `progio.txt` | `progio.elm` |
| 102 | `progio` | `out_cmp` | — | — | — | — | — |
| 103 | `readpipe` | `run_pipe` | `main` | `"pipe=[hello] big=70000"` | — | — | `readpipe.elm` |
| 104 | `dirunit` | `run` | `main` | `"alpha.txt,beta.txt,gamma/"` | — | — | `dirunit.elm` |
| 105 | `statunit` | `run` | `main` | `"s12-ok nd-ok reg-ok treg-ok mtime-ok s8-ok dir-ok nfile-ok tdir-ok miss-ok"` | — | — | `statunit.elm` |
| 106 | `statplus` | `run` | `main` | `"statplus-ok"` | — | — | `statplus.elm` |
| 107 | `rowpoly` | `run` | `main` | `34` | — | — | `rowpoly.elm` |
| 108 | `extrec` | `run` | `main` | `29` | — | — | `extrec.elm` |
| 109 | `insrec` | `run` | `main` | `105` | — | — | `insrec.elm` |
| 110 | `remrec` | `run` | `main` | `8` | — | — | `remrec.elm` |
| 111 | `rmprobe` | `run` | `main` | `6` | — | — | `rmprobe.elm` |
| 112 | `scopedup` | `run` | `main` | `17` | — | — | `scopedup.elm` |
| 113 | `recalias` | `run` | `main` | `33` | — | — | `recalias.elm` |
| 114 | `appendres` | `run` | `main` | `5` | — | — | `appendres.elm` |
| 115 | `tyerr_update_missing_field` | `compile_error` | — | `does not have field` | — | — | `tyerr_update_missing_field.elm` |
| 116 | `tyerr_ambiguous_append` | `compile_error` | — | `ambiguous` | — | — | `tyerr_ambiguous_append.elm` |
| 117 | `tyerr_numstr` | `compile_error` | — | `unify number with String` | — | — | `tyerr_numstr.elm` |
| 118 | `tyerr_arity` | `compile_error` | — | `apply non-function` | — | — | `tyerr_arity.elm` |
| 119 | `tyerr_remove_absent` | `compile_error` | — | `does not have field` | — | — | `tyerr_remove_absent.elm` |
| 120 | `rowgadt_select` | `compile_clean` | — | — | — | — | `rowgadt_select.elm` |
| 121 | `rowgadt_setx` | `compile_clean` | — | — | — | — | `rowgadt_setx.elm` |
| 122 | `rowgadt_absentfield` | `compile_error` | — | `is rigid` | — | — | `rowgadt_absentfield.elm` |
| 123 | `rowgadt_escape` | `compile_error` | — | `record does not have field l` | — | — | `rowgadt_escape.elm` |
| 124 | `rowgadt_eval` | `run` | `main` | `[cons 1 . true]` | — | — | `rowgadt_eval.elm` |
| 125 | `rowgadt_evalbad` | `compile_error` | — | `escaping row equation` | — | — | `rowgadt_evalbad.elm` |
| 126 | `rowgadt_het` | `run` | `main` | `"hi3"` | — | — | `rowgadt_het.elm` |
| 127 | `rowgadt_noescape` | `compile_error` | — | `is rigid` | — | — | `rowgadt_noescape.elm` |
| 128 | `rowgadt_l3i` | `run` | `main` | `"3"` | — | — | `rowgadt_l3i.elm` |
| 129 | `rowgadt_l3ii` | `compile_error` | — | `cannot unify {k:a\| b} with {\| a}` | — | — | `rowgadt_l3ii.elm` |
| 130 | `rowgadt_l3iii` | `run` | `main` | `1` | — | — | `rowgadt_l3iii.elm` |
| 131 | `rowgadt_hget` | `compile_clean` | — | — | — | — | `rowgadt_hget.elm` |
| 132 | `rowgadt_hget_bare` | `compile_clean` | — | — | — | — | `rowgadt_hget_bare.elm` |
| 133 | `rowgadt_hget_escape` | `compile_error` | — | `escaping row equation` | — | — | `rowgadt_hget_escape.elm` |
| 134 | `rowgadt_hget_badhead` | `compile_error` | — | `is rigid` | — | — | `rowgadt_hget_badhead.elm` |
| 135 | `rowgadt_escape_launder` | `compile_error` | — | `escaping row equation` | — | — | `rowgadt_escape_launder.elm` |
| 136 | `rowgadt_escape_wildcard` | `compile_error` | — | `escaping row equation` | — | — | `rowgadt_escape_wildcard.elm` |
| 137 | `rowgadt_ce1_prealias` | `compile_error` | — | `escaping row equation` | — | — | `rowgadt_ce1_prealias.elm` |
| 138 | `rowgadt_shape_rebuild` | `compile_clean` | — | — | — | — | `rowgadt_shape_rebuild.elm` |
| 139 | `rowgadt_dup_rebuild` | `compile_clean` | — | — | — | — | `rowgadt_dup_rebuild.elm` |
| 140 | `rowgadt_dup_fewer` | `compile_error` | — | `cannot unify a with {x:Int\|` | — | — | `rowgadt_dup_fewer.elm` |
| 141 | `rowgadt_fsm` | `run` | `main` | `"open:42"` | — | — | `rowgadt_fsm.elm` |
| 142 | `rowgadt_fsm_bad` | `compile_error` | — | `missing field closed` | — | — | `rowgadt_fsm_bad.elm` |
| 143 | `rowgadt_fsm_narrow` | `compile_error` | — | `cannot be unified with {broken:a\| b}` | — | — | `rowgadt_fsm_narrow.elm` |
| 144 | `rowgadt_fsm_nested` | `run` | `main` | `"open:42"` | — | — | `rowgadt_fsm_nested.elm` |
| 145 | `rowgadt_fsm_nested_bad` | `compile_error` | — | `cannot be unified with {broken:a\| b}` | — | — | `rowgadt_fsm_nested_bad.elm` |
| 146 | `rowgadt_lvar` | `run` | `main` | `"(1 + x)"` | — | — | `rowgadt_lvar.elm` |
| 147 | `rowgadt_lvar_refuse` | `compile_error` | — | `is rigid` | — | — | `rowgadt_lvar_refuse.elm` |
| 148 | `labelget` | `run` | `main` | `"7:hi"` | — | — | `labelget.elm` |
| 149 | `labelname` | `stagehook` | `main` | `"x"` | `LabelGen.emit labelgen_gen` | — | `labelname.elm` |
| 150 | `labelnarrow` | `run` | `main` | `"7:42"` | — | — | `labelnarrow.elm` |
| 151 | `labelrefuse` | `compile_error` | — | `is a label variable here` | — | — | `labelrefuse.elm` |
| 152 | `labeluser_type` | `run` | `main` | `"5"` | — | — | `labeluser_type.elm` |
| 153 | `labeluser_ctor` | `run` | `main` | `"x:y"` | — | — | `labeluser_ctor.elm` |
| 154 | `adtgaps` | `compile_error` | — | `non-exhaustive case` | — | — | `adtgaps.elm` |
| 155 | `refutneg` | `compile_error` | — | `non-exhaustive case` | — | — | `refutneg.elm` |
| 156 | `refutpos` | `run` | `main` | `5` | — | — | `refutpos.elm` |
| 157 | `refutbare` | `compile_error` | — | `non-exhaustive case` | — | — | `refutbare.elm` |
| 158 | `rowgadt_ce2_barevar` | `compile_error` | — | `cannot unify Int with String` | — | — | `rowgadt_ce2_barevar.elm` |
| 159 | `rowgadt_ce2_plain` | `compile_error` | — | `cannot unify RowgadtCe2Plain.Expr with String` | — | — | `rowgadt_ce2_plain.elm` |
| 160 | `rowgadt_ce3_fieldalias` | `compile_error` | — | `type variable a is rigid` | — | — | `rowgadt_ce3_fieldalias.elm` |
| 161 | `rowgadt_ce3a_tuple` | `compile_error` | — | `infinite type` | — | — | `rowgadt_ce3a_tuple.elm` |
| 162 | `rowgadt_ce3b_prealias` | `compile_error` | — | `infinite type` | — | — | `rowgadt_ce3b_prealias.elm` |
| 163 | `rowgadt_ce3c_let` | `compile_error` | — | `infinite type` | — | — | `rowgadt_ce3c_let.elm` |
| 164 | `liftself` | `run` | `main` | `515` | — | — | `liftself.elm` |
| 165 | `liftmutual` | `run` | `main` | `42` | — | — | `liftmutual.elm` |
| 166 | `liftfirstclass` | `run` | `main` | `100` | — | — | `liftfirstclass.elm` |
| 167 | `liftshadow` | `run` | `main` | `13` | — | — | `liftshadow.elm` |
| 168 | `liftfwd` | `run` | `main` | `6` | — | — | `liftfwd.elm` |
| 169 | `liftfwdmix` | `run` | `main` | `11` | — | — | `liftfwdmix.elm` |
| 170 | `liftnested` | `run` | `main` | `1002` | — | — | `liftnested.elm` |
| 171 | `liftnestedtuple` | `run` | `main` | `1003` | — | — | `liftnestedtuple.elm` |
| 172 | `liftnestedfinal` | `run` | `main` | `1002` | — | — | `liftnestedfinal.elm` |
| 173 | `liftnestedrec` | `run` | `main` | `100` | — | — | `liftnestedrec.elm` |
| 174 | `liftdelegate` | `run` | `main` | `5` | — | — | `liftdelegate.elm` |
| 175 | `liftdelegmut` | `run` | `main` | `0` | — | — | `liftdelegmut.elm` |
| 176 | `liftprelude` | `run` | `main` | `7` | — | — | `liftprelude.elm` |
| 177 | `liftenclosing` | `run` | `main` | `100` | — | — | `liftenclosing.elm` |
| 178 | `liftseqcap` | `run` | `main` | `2` | — | — | `liftseqcap.elm` |
| 179 | `liftfwdback` | `run` | `main` | `6` | — | — | `liftfwdback.elm` |
| 180 | `liftcapconfl` | `run` | `main` | `51` | — | — | `liftcapconfl.elm` |
| 181 | `liftcapconfl2` | `run` | `main` | `51` | — | — | `liftcapconfl2.elm` |
| 182 | `liftmodfwd` | `run` | `main` | `999` | — | — | `liftmodfwd.elm` |
| 183 | `liftpreludefwd` | `run` | `main` | `2` | — | — | `liftpreludefwd.elm` |
| 184 | `liftprelfwdfn` | `run` | `main` | `1000` | — | — | `liftprelfwdfn.elm` |
| 185 | `liftstaycall` | `run` | `main` | `702` | — | — | `liftstaycall.elm` |
| 186 | `liftdisjoint` | `run` | `main` | `35` | — | — | `liftdisjoint.elm` |
| 187 | `liftvaluecycle` | `compile_error` | — | `unknown name: v` | — | — | `liftvaluecycle.elm` |
| 188 | `liftrefuse` | `compile_error` | — | `unknown name: a` | — | — | `liftrefuse.elm` |
| 189 | `liftstayfwd` | `run` | `main` | `999` | — | — | `liftstayfwd.elm` |
| 190 | `liftcycshadows` | `run` | `main` | `0` | — | — | `liftcycshadows.elm` |
| 191 | `liftrelaxleak` | `run` | `main` | `999` | — | — | `liftrelaxleak.elm` |
| 192 | `liftdisjointshadow` | `run` | `main` | `3` | — | — | `liftdisjointshadow.elm` |
| 193 | `natcalloverflow` | `natdepth` | `main` | `500500` | `1000 20000 100000` | — | `natcalloverflow.elm` |
| 194 | `intcorner` | `intproc` | `wrapmul` | `0\|0\|` | `1` | — | `intcorner.elm` |
| 195 | `intcorner` | `intproc` | `truncdiv` | `0\|-3\|` | `7` | — | `intcorner.elm` |
| 196 | `intcorner` | `intproc` | `divzero` | `1\|\|qbe-rt: division by zero: `// 0` has no i64 value` | `0` | — | `intcorner.elm` |
| 197 | `intcorner` | `intproc` | `minbyneg` | `1\|\|qbe-rt: division overflow: `INT64_MIN // -1` is 2^63, which is not an i64` | `1` | — | `intcorner.elm` |
| 198 | `intbig` | `intproc` | `maxi64` | `0\|9223372036854775807\|` | — | — | `intbig.elm` |
| 199 | `intbig` | `intproc` | `mini64` | `0\|-9223372036854775808\|` | — | — | `intbig.elm` |
| 200 | `intbig` | `intproc` | `above53` | `0\|9007199254740993\|` | — | — | `intbig.elm` |
| 201 | `intbig` | `intproc` | `bigmul` | `0\|1152921504606846975\|` | — | — | `intbig.elm` |
| 202 | `intbig` | `intproc` | `bigdiff` | `0\|1152921504606846976\|` | — | — | `intbig.elm` |
| 203 | `intbig` | `intproc` | `hexmax` | `0\|9223372036854775807\|` | — | — | `intbig.elm` |
| 204 | `intbig` | `intproc` | `patmatch` | `0\|1\|` | `9223372036854775807` | — | `intbig.elm` |
| 205 | `intbig` | `intproc` | `patmatch` | `0\|0\|` | `5` | — | `intbig.elm` |
| 206 | `inttoobigparse` | `intreject` | — | `parse error at row 16 column 5: integer literal `99999999999999999999` is out of range: this language's Int is a signed 64-bit integer` | — | — | `inttoobigparse.elm` |
| 207 | `inttoobig` | `intreject` | — | `integer literal `9223372036854775808` is out of range: it is the magnitude of INT64_MIN` | — | — | `inttoobig.elm` |
| 208 | `inttoobighex` | `intreject` | — | `integer literal `9223372036854775808` is out of range: it is the magnitude of INT64_MIN` | — | — | `inttoobighex.elm` |
| 209 | `boxfloat` | `intproc` | `boxadd` | `0\|1152921504606847000.0\|` | — | — | `boxfloat.elm` |
| 210 | `boxfloat` | `intproc` | `boxaddrev` | `0\|1152921504606847000.0\|` | — | — | `boxfloat.elm` |
| 211 | `boxfloat` | `intproc` | `boxbigsum` | `0\|11152921504606847000.0\|` | — | — | `boxfloat.elm` |
| 212 | `boxfloat` | `intproc` | `boxaddint` | `0\|2305843009213693953\|` | — | — | `boxfloat.elm` |
| 213 | `boxfloat` | `intproc` | `boxnegint` | `0\|-2305843009213693952\|` | — | — | `boxfloat.elm` |
| 214 | `boxfloat` | `intproc` | `boxnegbox` | `0\|-2305843009213693954\|` | — | — | `boxfloat.elm` |
| 215 | `cmpfast` | `intproc` | `ltfix` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 216 | `cmpfast` | `intproc` | `lefix` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 217 | `cmpfast` | `intproc` | `gtfix` | `0\|0\|` | `1` | — | `cmpfast.elm` |
| 218 | `cmpfast` | `intproc` | `gefix` | `0\|0\|` | `1` | — | `cmpfast.elm` |
| 219 | `cmpfast` | `intproc` | `boolgt` | `0\|false\|` | `1` | — | `cmpfast.elm` |
| 220 | `cmpfast` | `intproc` | `ltfloat` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 221 | `cmpfast` | `intproc` | `boxedlt` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 222 | `cmpfast` | `intproc` | `boxfix` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 223 | `cmpfast` | `intproc` | `nanlt` | `0\|0\|` | `1` | — | `cmpfast.elm` |
| 224 | `cmpfast` | `intproc` | `nanle` | `0\|0\|` | `1` | — | `cmpfast.elm` |
| 225 | `cmpfast` | `intproc` | `inflt` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 226 | `cmpfast` | `intproc` | `infge` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 227 | `intpow` | `intproc` | `powsmall` | `0\|1024\|` | — | — | `intpow.elm` |
| 228 | `intpow` | `intproc` | `powzero` | `0\|1\|` | — | — | `intpow.elm` |
| 229 | `intpow` | `intproc` | `powwrap` | `0\|0\|` | — | — | `intpow.elm` |
| 230 | `intpow` | `intproc` | `powbig` | `0\|4052555153018976267\|` | — | — | `intpow.elm` |
| 231 | `intpow` | `intproc` | `powneg` | `1\|\|qbe-rt: negative exponent: `^` requires an exponent >= 0` | `1` | — | `intpow.elm` |
| 232 | `floatkernel` | `intproc` | `sqrtt` | `0\|1.5\|` | — | — | `floatkernel.elm` |
| 233 | `floatkernel` | `intproc` | `sqrttwo` | `0\|1.4142135623730951\|` | — | — | `floatkernel.elm` |
| 234 | `floatkernel` | `intproc` | `logbasetwo` | `0\|10.0\|` | — | — | `floatkernel.elm` |
| 235 | `floatkernel` | `intproc` | `logbasten` | `0\|2.9999999999999996\|` | — | — | `floatkernel.elm` |
| 236 | `floatkernel` | `intproc` | `logbasee` | `0\|1.6094379124341003\|` | — | — | `floatkernel.elm` |
| 237 | `floatkernel` | `intproc` | `sint` | `0\|0.8414709848078965\|` | — | — | `floatkernel.elm` |
| 238 | `floatkernel` | `intproc` | `cost` | `0\|0.5403023058681398\|` | — | — | `floatkernel.elm` |
| 239 | `floatkernel` | `intproc` | `tant` | `0\|1.5574077246549023\|` | — | — | `floatkernel.elm` |
| 240 | `floatkernel` | `intproc` | `asint` | `0\|0.5235987755982989\|` | — | — | `floatkernel.elm` |
| 241 | `floatkernel` | `intproc` | `acost` | `0\|1.0471975511965979\|` | — | — | `floatkernel.elm` |
| 242 | `floatkernel` | `intproc` | `atant` | `0\|0.7853981633974483\|` | — | — | `floatkernel.elm` |
| 243 | `floatkernel` | `intproc` | `atan2t` | `0\|0.4636476090008061\|` | — | — | `floatkernel.elm` |
| 244 | `floatkernel` | `intproc` | `et` | `0\|2.718281828459045\|` | — | — | `floatkernel.elm` |
| 245 | `floatkernel` | `intproc` | `pit` | `0\|3.141592653589793\|` | — | — | `floatkernel.elm` |
| 246 | `floatkernel` | `intproc` | `degreet` | `0\|3.141592653589793\|` | — | — | `floatkernel.elm` |
| 247 | `floatkernel` | `intproc` | `degreet60` | `0\|1.0471975511965976\|` | — | — | `floatkernel.elm` |
| 248 | `floatkernel` | `intproc` | `radianst` | `0\|1.0\|` | — | — | `floatkernel.elm` |
| 249 | `floatkernel` | `intproc` | `turnst` | `0\|3.141592653589793\|` | — | — | `floatkernel.elm` |
| 250 | `floatkernel` | `intproc` | `roundt` | `0\|3\|` | — | — | `floatkernel.elm` |
| 251 | `floatkernel` | `intproc` | `roundneg` | `0\|-2\|` | — | — | `floatkernel.elm` |
| 252 | `floatkernel` | `intproc` | `roundez` | `0\|0\|` | — | — | `floatkernel.elm` |
| 253 | `floatkernel` | `intproc` | `roundhalf` | `0\|0\|` | — | — | `floatkernel.elm` |
| 254 | `floatkernel` | `intproc` | `floort` | `0\|2\|` | — | — | `floatkernel.elm` |
| 255 | `floatkernel` | `intproc` | `floorneg` | `0\|-3\|` | — | — | `floatkernel.elm` |
| 256 | `floatkernel` | `intproc` | `ceilt` | `0\|3\|` | — | — | `floatkernel.elm` |
| 257 | `floatkernel` | `intproc` | `ceilneg` | `0\|-2\|` | — | — | `floatkernel.elm` |
| 258 | `floatkernel` | `intproc` | `trunct` | `0\|2\|` | — | — | `floatkernel.elm` |
| 259 | `floatkernel` | `intproc` | `truncneg` | `0\|-2\|` | — | — | `floatkernel.elm` |
| 260 | `floatkernel` | `intproc` | `isnansq` | `0\|1\|` | — | — | `floatkernel.elm` |
| 261 | `floatkernel` | `intproc` | `isnanplain` | `0\|0\|` | — | — | `floatkernel.elm` |
| 262 | `floatkernel` | `intproc` | `isnannull` | `0\|1\|` | — | — | `floatkernel.elm` |
| 263 | `floatkernel` | `intproc` | `isinft` | `0\|1\|` | — | — | `floatkernel.elm` |
| 264 | `floatkernel` | `intproc` | `isinfplain` | `0\|0\|` | — | — | `floatkernel.elm` |
| 265 | `floatkernel` | `intproc` | `roundnan` | `1\|\|qbe-rt: round: NaN or Infinity has no Int value` | — | — | `floatkernel.elm` |
| 266 | `floatkernel` | `intproc` | `floorinf` | `1\|\|qbe-rt: floor: NaN or Infinity has no Int value` | — | — | `floatkernel.elm` |
| 267 | `floatkernel` | `intproc` | `ceilinf` | `1\|\|qbe-rt: ceiling: NaN or Infinity has no Int value` | — | — | `floatkernel.elm` |
| 268 | `floatkernel` | `intproc` | `truncinf` | `1\|\|qbe-rt: truncate: NaN or Infinity has no Int value` | — | — | `floatkernel.elm` |
| 269 | `letstar` | `letrow` | `main` | `42` | — | — | `letstar.elm` |
| 270 | `letstar` | `letrow` | `andplus` | `42` | — | — | `letstar.elm` |
| 271 | `letstar` | `letrow` | `shortcircuit` | `-1` | — | — | `letstar.elm` |
| 272 | `letstar_res` | `letrow` | `main` | `42` | — | — | `letstar_res.elm` |
| 273 | `letstar_res` | `letrow` | `andplus` | `42` | — | — | `letstar_res.elm` |
| 274 | `letstar_res` | `letrow` | `shortcircuit` | `-1` | — | — | `letstar_res.elm` |
| 275 | `letstar_nobind` | `intreject` | — | `type error at 11:5: unknown name: andThen` | — | — | `letstar_nobind.elm` |
| 276 | `letstar_mixed` | `intreject` | — | `cannot unify Prelude.Maybe number with Prelude.Result` | — | — | `letstar_mixed.elm` |
| 277 | `letstar_ambig` | `intreject` | — | `is imported via `exposing` from two different modules: Maybe and Result` | — | — | `letstar_ambig.elm` |
| 278 | `letstar_three` | `intreject` | — | ``let+` takes exactly two bindings` | — | — | `letstar_three.elm` |
| 279 | `stageemit` | `stagerow` | `main` | `"hello, world!"` | — | — | `stageemit.elm` |
| 280 | `stagegen` | `stagerow` | `main` | `"module StageEmit exposing (main)\n\nmain : String\nmain = "hello, world!"\n"` | — | — | `stagegen.elm` |
| 281 | `stagewords` | `stagerow` | `main` | `"dot.sep 2 and bob"` | — | — | `stagewords.elm` |
| 282 | `stagewords` | `stagerow` | `blank` | `""` | — | — | `stagewords.elm` |
| 283 | `stageemit` | `stagesame` | — | `stagegen.module` | — | — | `stageemit.elm` |
| 284 | `stagenoq` | `intreject` | — | `a splice `.~e.` is only valid inside a quote` | — | — | `stagenoq.elm` |
| 285 | `stageopen` | `intreject` | — | `unterminated quote: the template must be closed with `>.`` | — | — | `stageopen.elm` |
| 286 | `stagensp` | `stagereject` | — | `cannot unify number with String` | — | — | `stagensp.elm` |
| 287 | `typedquote_clean` | `stagerow` | `main` | `"40 + 2"` | — | — | `typedquote_clean.elm` |
| 288 | `typedquote_mini` | `stagerow` | `main` | `"(n) + ((n) + (n))"` | — | — | `typedquote_mini.elm` |
| 289 | `typedquote_residual` | `stagerow` | `main` | `"(1) + ((2) + (3))"` | — | — | `typedquote_residual.elm` |
| 290 | `typedquote_escape` | `stagereject` | — | `CodeResult tier_R` | — | — | `typedquote_escape.elm` |
| 291 | `typedquote_badbody` | `stagereject` | — | `cannot unify number with String` | — | — | `typedquote_badbody.elm` |
| 292 | `typedquote_badsplice` | `stagereject` | — | `cannot unify number with Code` | — | — | `typedquote_badsplice.elm` |
| 293 | `typedquote_notstring` | `stagereject` | — | `cannot unify Code {} Int with String` | — | — | `typedquote_notstring.elm` |
| 294 | `typedquote_binder_unchecked` | `stagereject` | — | `cannot unify a -> number with Int` | — | — | `typedquote_binder_unchecked.elm` |
| 295 | `typedquote_openrender` | `stagereject` | — | `open code cannot be rendered: bind x first` | — | — | `typedquote_openrender.elm` |
| 296 | `typedquote_labelref_rigid` | `stagereject` | — | `a label reference needs its label in the code` | — | — | `typedquote_labelref_rigid.elm` |
| 297 | `typedquote_binder_wronglabel` | `stagereject` | — | `a label binder must name a label the code` | — | — | `typedquote_binder_wronglabel.elm` |
| 298 | `typedquote_binder_dup` | `stagereject` | — | `a label binder must name a label the code` | — | — | `typedquote_binder_dup.elm` |
| 299 | `typedquote_binder_open` | `stagereject` | — | `open code cannot be rendered: bind y first` | — | — | `typedquote_binder_open.elm` |
| 300 | `typedquote_binder_escape` | `stagereject` | — | `escaping row equation` | — | — | `typedquote_binder_escape.elm` |
| 301 | `typedquote_binder_badname` | `stagereject` | — | `a label binder` | — | — | `typedquote_binder_badname.elm` |
| 302 | `typedquote_binder_ok` | `stagerow` | `main` | `"(\\x -> x + 1)"` | — | — | `typedquote_binder_ok.elm` |
| 303 | `typedquote_ref_merge` | `stagerow` | `main` | `"(\\x -> (\\y -> x + y))"` | — | — | `typedquote_ref_merge.elm` |
| 304 | `d3row` | `d3row` | `main` | `15` | — | — | `d3row.elm` |
| 305 | `labelenvget` | `labelenvget` | `main` | `"52"` | — | — | `labelenvget.elm` |
| 306 | `labelenv_noeq` | `intreject` | — | `is rigid (from the signature) and cannot be unified with {a:b\| c}` | — | — | `labelenv_noeq.elm` |
| 307 | `labelenv_absorb` | `intreject` | — | `cannot be unified with {a:Int\| b}` | — | — | `labelenv_absorb.elm` |
| 308 | `labelenv_leak` | `intreject` | — | `cannot be unified with {a:Int\| b}` | — | — | `labelenv_leak.elm` |
| 309 | `labelenv_wildcard` | `intreject` | — | `cannot be unified with {a:Int\| b}` | — | — | `labelenv_wildcard.elm` |
| 310 | `labelenv_twolabels` | `intreject` | — | `cannot be unified with {a:Int\| b}` | — | — | `labelenv_twolabels.elm` |
| 311 | `labelenv_krow` | `intreject` | — | `cannot be unified with {y:Int\| a}` | — | — | `labelenv_krow.elm` |
| 312 | `labelenv_quote` | `stagereject` | — | `CodeResult tier_R` | — | — | `labelenv_quote.elm` |
| 313 | `stagehook_main` | `stagehook` | `main` | `"20:30:0"` | `StageHookGen.emit stagehook_gen` | — | `stagehook_main.elm` |
| 314 | `stagehook_main` | `stagehooktwin` | `main` | `"20:30:0"` | — | — | `stagehook_main.elm` |
| 315 | `stagehook_main` | `stagetext` | `main` | `stagehookspec` | `StageHookGen.emit stagehook_gen` | — | `stagehook_main.elm` |
| 316 | `stagehook_main` | `stagedet` | `main` | `stagehookspec` | `StageHookGen.emit stagehook_gen` | — | `stagehook_main.elm` |
| 317 | `stagehook_bad` | `stagerefuse` | — | `type error at 4:1: cannot unify String with Int` | — | — | `stagehook_bad.elm` |
| 318 | `stagehook_nomod` | `stagerefuse` | — | `declares no `module <Name>` header` | — | — | `stagehook_nomod.elm` |
| 319 | `stagedinterp_main` | `stagedinterp` | `main` | `"3:10:7:104:9:true:512256000"` | — | — | `StagedMain.elm` |
| 320 | `stagedinterp_main` | `stagedinterptwin` | `main` | `"3:10:7:104:9:true:512256000"` | — | — | `StagedTwin.elm` |
| 321 | `stagedinterp_main` | `stagedinterpdet` | `main` | `StagedEmit` | — | — | `StagedMain.elm` |
| 322 | `stagedinterp_main` | `stageinterptext` | `main` | `StagedEmit` | `StagedEmit stagedinterp.module` | — | `StagedMain.elm` |
| 323 | `stagedtyped_main` | `stagedtyped` | `main` | `"3:10:7:104:9:true:512256000"` | — | — | `StagedTypedMain.elm` |
| 324 | `stagedtyped_main` | `stagedtypedtext` | `main` | `StagedTypedEmit` | `text StagedTypedEmit stagedtyped.module` | — | `StagedTypedMain.elm` |
| 325 | `stagedtyped_main` | `stagedtypeddet` | `main` | `StagedTypedEmit` | `det StagedTypedEmit` | — | `StagedTypedMain.elm` |
| 326 | `stagedtyped_oracle` | `stagedtypedoracle` | `main` | `"p1=ok:p2=ok:pb=ok:p3=ok:p4=ok:p5=ok:bench=ok"` | — | — | `StagedTypedOracle.elm` |
| 327 | `stagedtyped_open` | `stagedtypedopen` | — | `open code cannot be rendered: bind x first` | `open open code cannot be rendered: bind x first` | — | `StagedTypedMain.elm` |
| 328 | `letstar` | `expandrow` | — | `expected/letstar.txt` | — | — | `letstar.elm` |
| 329 | `argument` | `expandrow` | — | `expected/argument.txt` | — | — | `argument.elm` |
| 330 | `nesting` | `expandrow` | — | `expected/nesting.txt` | — | — | `nesting.elm` |
| 331 | `letplus` | `expandrow` | — | `expected/letplus.txt` | — | — | `letplus.elm` |
| 332 | `quotes` | `expandrow` | — | `expected/quotes.txt` | — | — | `quotes.elm` |
| 333 | `noedits` | `expandrow` | — | `expected/noedits.txt` | — | — | `noedits.elm` |

---
Generated from `tests/elm-fixtures/run-elm-gate.sh`; 333 checks.
