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

**575 registered checks.** Run from the repo root, the gate prints
`PASS=575 FAIL=0` on the frozen artifact. `docs/research/osier-paper.md`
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
| `jsrun` | `jsrun` | the fixture compiled a SECOND time through the JS backend (`OSIER_BACKEND=js QBE_VALREP=val`, one extra batch so the corpus is paid once) and run by `node`; its stdout must print `expected` — U4's MATCH set of the W4/W6 sweep (113 of the no-arg `natrun` rows; the rows that refuse at compile or diverge stay out, because a refusal would fail the batch and a divergence would pin a known wrong answer) |
| `jsfallback` | `jsfallback` | as `jsrun`, on the host's NO-WEBASSEMBLY path: `tools/wasm/wasm-fallback.sh` builds the wasm2js sidecar beside the artifact, `OSIER_NO_WASM=1 node` runs it (the sidecar is then REQUIRED, so a missing or broken one is a named FAIL) and stdout must print `expected` — U4b's 13, the fixtures W5b proved three ways: the export name wasm2js mangles, the i64/box boundary, the tail drivers |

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
| 12 | `defuncv` | `run` | `main` | `15` | — | — | `defuncv.elm` |
| 13 | `defuncv` | `run` | `tailSite` | `4` | `3` | — | `defuncv.elm` |
| 14 | `defuncv` | `run` | `nonTailSite` | `90` | `5` | — | `defuncv.elm` |
| 15 | `defuncv` | `run` | `twoUse` | `9` | `3` | — | `defuncv.elm` |
| 16 | `defuncv` | `run` | `strCap` | `"ab!"` | — | — | `defuncv.elm` |
| 17 | `defuncv` | `run` | `listCap` | `13` | `1` | — | `defuncv.elm` |
| 18 | `defuncv` | `run` | `recCap` | `6` | `3` | — | `defuncv.elm` |
| 19 | `defuncv` | `run` | `recSelf` | `3` | `3` | — | `defuncv.elm` |
| 20 | `defuncv` | `run` | `overapp` | `6` | `3` | — | `defuncv.elm` |
| 21 | `defuncv` | `run` | `nested` | `5` | `3` | — | `defuncv.elm` |
| 22 | `defuncv` | `run` | `multiCap` | `211` | `1 2` | — | `defuncv.elm` |
| 23 | `defuncv` | `run` | `rawCap` | `14` | `3` | — | `defuncv.elm` |
| 24 | `lexselftail` | `run` | `main` | `500500` | — | — | `lexselftail.elm` |
| 25 | `applytwice` | `run` | `main` | `12` | — | — | `applytwice.elm` |
| 26 | `countdown` | `run` | `countdown` | `0` | `100000` | — | `countdown.elm` |
| 27 | `eqlist` | `run` | `main` | `true` | — | — | `eqlist.elm` |
| 28 | `const` | `run` | `answer` | `42` | — | — | `const.elm` |
| 29 | `partial` | `run` | `main` | `8` | — | — | `partial.elm` |
| 30 | `subpartial` | `run` | `main` | `2` | — | — | `subpartial.elm` |
| 31 | `overapply` | `run` | `main` | `10` | — | — | `overapply.elm` |
| 32 | `curry` | `run` | `main` | `3` | — | — | `curry.elm` |
| 33 | `opvalue` | `run` | `main` | `3` | — | — | `opvalue.elm` |
| 34 | `crossref` | `run` | `main` | `42` | — | — | `crossref.elm` |
| 35 | `selfqual` | `run` | `main` | `42` | — | — | `selfqual.elm` |
| 36 | `listcase` | `run` | `main` | `15` | — | — | `listcase.elm` |
| 37 | `adteval` | `run` | `main` | `20` | — | — | `adteval.elm` |
| 38 | `adtcase` | `run` | `main` | `13` | — | — | `adtcase.elm` |
| 39 | `letcase` | `run` | `main` | `4` | — | — | `letcase.elm` |
| 40 | `countcase` | `run` | `main` | `0` | — | — | `countcase.elm` |
| 41 | `symeq` | `run` | `main` | `1` | — | — | `symeq.elm` |
| 42 | `fdstream` | `run` | `main` | `1` | — | — | `fdstream.elm` |
| 43 | `patterns` | `run` | `main` | `1151` | — | — | `patterns.elm` |
| 44 | `boolcase` | `run` | `main` | `0` | — | — | `boolcase.elm` |
| 45 | `records` | `run` | `main` | `40` | — | — | `records.elm` |
| 46 | `shortcircuit` | `run` | `main` | `1` | — | — | `shortcircuit.elm` |
| 47 | `biglist` | `run` | `main` | `2003000` | — | — | `biglist.elm` |
| 48 | `strings` | `run` | `main` | `"6:5:x, y, z"` | — | — | `strings.elm` |
| 49 | `multimod` | `run2` | `main` | `42` | — | — | `multimod.elm` |
| 50 | `floatlit` | `run` | `main` | `2.0` | — | — | `floatlit.elm` |
| 51 | `floatarith` | `run` | `main` | `4.0` | — | — | `floatarith.elm` |
| 52 | `floatdiv` | `run` | `main` | `3.5` | — | — | `floatdiv.elm` |
| 53 | `floatmix` | `run` | `main` | `3.5` | — | — | `floatmix.elm` |
| 54 | `floatcmp` | `run` | `main` | `true` | — | — | `floatcmp.elm` |
| 55 | `floatfun` | `run` | `area` | `12.0` | `2.0` | — | `floatfun.elm` |
| 56 | `floatpartial` | `run` | `main` | `3.5` | — | — | `floatpartial.elm` |
| 57 | `floatineq` | `run` | `main` | `true` | — | — | `floatineq.elm` |
| 58 | `tofloatexp` | `intproc` | `e6022` | `0\|"6.022e+23"\|` | — | — | `tofloatexp.elm` |
| 59 | `tofloatexp` | `intproc` | `eneg7` | `0\|"1e-7"\|` | — | — | `tofloatexp.elm` |
| 60 | `tofloatexp` | `intproc` | `denormal` | `0\|"4.9406564584124655e-16"\|` | — | — | `tofloatexp.elm` |
| 61 | `tofloatexp` | `intproc` | `negfrac` | `0\|"-0.0025"\|` | — | — | `tofloatexp.elm` |
| 62 | `tofloatexp` | `intproc` | `plain` | `0\|"1.602177"\|` | — | — | `tofloatexp.elm` |
| 63 | `tofloatexp` | `intproc` | `bigexp` | `0\|"1e+22 1e+23"\|` | — | — | `tofloatexp.elm` |
| 64 | `tofloatexp` | `intproc` | `tinyexp` | `0\|"1e-22"\|` | — | — | `tofloatexp.elm` |
| 65 | `tofloatexp` | `intproc` | `bits` | `0\|"ok ok ok ok ok ok ok ok"\|` | — | — | `tofloatexp.elm` |
| 66 | `tofloatexp` | `intproc` | `rejects` | `0\|"Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing"\|` | — | — | `tofloatexp.elm` |
| 67 | `typelit` | `intproc` | `floatarg` | `0\|4.0\|` | — | — | `typelit.elm` |
| 68 | `typelit` | `intproc` | `intarg` | `0\|4\|` | — | — | `typelit.elm` |
| 69 | `typelit` | `intproc` | `flexlit` | `0\|3\|` | — | — | `typelit.elm` |
| 70 | `typelit` | `intproc` | `negfloat` | `0\|-3.0\|` | — | — | `typelit.elm` |
| 71 | `typelit` | `intproc` | `negint` | `0\|-3\|` | — | — | `typelit.elm` |
| 72 | `monolit` | `intproc` | `main` | `0\|6765\|` | — | — | `monolit.elm` |
| 73 | `mxint` | `run` | `main` | `175` | — | — | `mxint.elm` |
| 74 | `mxstring` | `run` | `main` | `"2:Ann, Bo\|Hi Ann!"` | — | — | `mxstring.elm` |
| 75 | `iofile` | `run_io` | `main` | `"echo:hello\n"` | — | `hello.txt` | `iofile.elm` |
| 76 | `iofile` | `out_cmp` | — | — | — | — | — |
| 77 | `ioecho` | `run_io` | `main` | `hello\nworld\n2` | — | `echo.txt` | `ioecho.elm` |
| 78 | `readfile` | `run` | `main` | `runtime: cannot open file for read-file-as-string\n"hello=[hello\n] missing=[] empty=[] big=70000/tail-ok"` | — | — | `readfile.elm` |
| 79 | `taskpure` | `run` | `main` | `42` | — | — | `taskpure.elm` |
| 80 | `taskseq` | `run` | `main` | `6` | — | — | `taskseq.elm` |
| 81 | `taskattempt` | `run` | `main` | `"boom"` | — | — | `taskattempt.elm` |
| 82 | `execpipe` | `run` | `main` | `"0\|ho\|"` | — | — | `execpipe.elm` |
| 83 | `execenv` | `run` | `main` | `"hello\|1\|/tmp"` | — | — | `execenv.elm` |
| 84 | `execglob` | `run` | `main` | `"tests/elm-fixtures/globdir/?\|.\ntests/elm-fixtures/globdir/*\|.,..,x.txt\ntests/elm-fixtures/globdir/.*\|.,..\nexecbig.txt,execchain.txt,execenv.txt,execfallback.out.txt,execfallback.txt,execglob.txt,exechost.txt,execmal.txt,execnofile.txt,execpipe.txt,execsubchain.txt"` | — | — | `execglob.elm` |
| 85 | `asyncorder` | `run` | `main` | `"file,ran"` | — | — | `asyncorder.elm` |
| 86 | `fastexec` | `run` | `main` | `"0\|hi\n\|"` | — | — | `fastexec.elm` |
| 87 | `exechost` | `runhost` | `main` | `"3\|88894\|12345678910\|oops"` | — | — | `exechost.elm` |
| 88 | `execfallback` | `runhost` | `main` | `"ok"` | — | — | `execfallback.elm` |
| 89 | `execfallback` | `out_cmp` | — | — | — | — | — |
| 90 | `execmal` | `run` | `main` | `qbe-rt: qbe-rt: halt (a Mid prim reached its halt arm)` | — | — | `execmal.elm` |
| 91 | `execchain` | `run` | `main` | `"0\|start\nor-ran\nend\n\|"` | — | — | `execchain.elm` |
| 92 | `execsubchain` | `run` | `main` | `"0\|a\nb\n\|"` | — | — | `execsubchain.elm` |
| 93 | `execbig` | `run` | `main` | `"0\|168894\|0"` | — | — | `execbig.elm` |
| 94 | `execnofile` | `run` | `main` | `"1\|\|Input redirect file not found: no-such-file.txt\n"` | — | — | `execnofile.elm` |
| 95 | `asyncpure` | `run` | `main` | `"abc"` | — | — | `asyncpure.elm` |
| 96 | `signaldeath` | `sigdeath` | `main` | `"137\|\|"` | — | — | `signaldeath.elm` |
| 97 | `signaldeathasync` | `sigdeath` | `main` | `"137\|\|"` | — | — | `signaldeathasync.elm` |
| 98 | `dup` | `compile_error` | — | `duplicate top-level definition in Dup: f` | — | — | `dup.elm` |
| 99 | `shadowerr` | `compile_error` | — | `is both a top-level definition and imported via` | — | — | `shadowerr.elm` |
| 100 | `shadowtyperr` | `compile_error` | — | `is both a top-level definition and imported via` | — | — | `shadowtyperr.elm` |
| 101 | `ambimperr` | `compile_error` | — | `from two different modules` | — | — | `ambimperr.elm` |
| 102 | `cmporder` | `run` | `main` | `"LT GT EQ LT EQ LT GT EQ LT EQ LT EQ GT LT EQ LT LT EQ"` | — | — | `cmporder.elm` |
| 103 | `resultmaybe` | `run` | `main` | `"42 7 12 N 1 0 7 N 123 O42 E 9 5 O42 E E4 77 N O8 E 1 0 O6"` | — | — | `resultmaybe.elm` |
| 104 | `dictbasic` | `run` | `main` | `-1956` | — | — | `dictbasic.elm` |
| 105 | `setops` | `run` | `main` | `168` | — | — | `setops.elm` |
| 106 | `dictstress` | `run` | `main` | `1533354` | — | — | `dictstress.elm` |
| 107 | `bitwise` | `run` | `main` | `446` | — | — | `bitwise.elm` |
| 108 | `arraybasic` | `run` | `main` | `20799` | — | — | `arraybasic.elm` |
| 109 | `arraystress` | `run` | `main` | `7947531` | — | — | `arraystress.elm` |
| 110 | `vecfill` | `run` | `fill` | `499999500000` | `1000000` | — | `vecfill.elm` |
| 111 | `strunit` | `run` | `main` | `"111111111111111111111111111111111111111111111111111\|42.5\|2.0\|  一"` | — | — | `strunit.elm` |
| 112 | `p2pad` | `run` | `main` | `"11111111111111\|========================================\|    ab\|ab    "` | — | — | `p2pad.elm` |
| 113 | `nowunit` | `run` | `main` | `"now-ok order-ok"` | — | — | `nowunit.elm` |
| 114 | `progio` | `run_hostio` | `main` | `echo:01234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789\n"01234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789\|set\|pid-ok\|/tmp"` | — | `progio.txt` | `progio.elm` |
| 115 | `progio` | `out_cmp` | — | — | — | — | — |
| 116 | `readpipe` | `run_pipe` | `main` | `"pipe=[hello] big=70000"` | — | — | `readpipe.elm` |
| 117 | `dirunit` | `run` | `main` | `"alpha.txt,beta.txt,gamma/"` | — | — | `dirunit.elm` |
| 118 | `statunit` | `run` | `main` | `"s12-ok nd-ok reg-ok treg-ok mtime-ok s8-ok dir-ok nfile-ok tdir-ok miss-ok"` | — | — | `statunit.elm` |
| 119 | `statplus` | `run` | `main` | `"statplus-ok"` | — | — | `statplus.elm` |
| 120 | `rowpoly` | `run` | `main` | `34` | — | — | `rowpoly.elm` |
| 121 | `extrec` | `run` | `main` | `29` | — | — | `extrec.elm` |
| 122 | `insrec` | `run` | `main` | `105` | — | — | `insrec.elm` |
| 123 | `remrec` | `run` | `main` | `8` | — | — | `remrec.elm` |
| 124 | `rmprobe` | `run` | `main` | `6` | — | — | `rmprobe.elm` |
| 125 | `scopedup` | `run` | `main` | `17` | — | — | `scopedup.elm` |
| 126 | `recalias` | `run` | `main` | `33` | — | — | `recalias.elm` |
| 127 | `appendres` | `run` | `main` | `5` | — | — | `appendres.elm` |
| 128 | `tyerr_update_missing_field` | `compile_error` | — | `does not have field` | — | — | `tyerr_update_missing_field.elm` |
| 129 | `tyerr_ambiguous_append` | `compile_error` | — | `ambiguous` | — | — | `tyerr_ambiguous_append.elm` |
| 130 | `tyerr_numstr` | `compile_error` | — | `unify number with String` | — | — | `tyerr_numstr.elm` |
| 131 | `tyerr_arity` | `compile_error` | — | `apply non-function` | — | — | `tyerr_arity.elm` |
| 132 | `tyerr_remove_absent` | `compile_error` | — | `does not have field` | — | — | `tyerr_remove_absent.elm` |
| 133 | `rowgadt_select` | `compile_clean` | — | — | — | — | `rowgadt_select.elm` |
| 134 | `rowgadt_setx` | `compile_clean` | — | — | — | — | `rowgadt_setx.elm` |
| 135 | `rowgadt_absentfield` | `compile_error` | — | `is rigid` | — | — | `rowgadt_absentfield.elm` |
| 136 | `rowgadt_escape` | `compile_error` | — | `record does not have field l` | — | — | `rowgadt_escape.elm` |
| 137 | `rowgadt_eval` | `run` | `main` | `[cons 1 . true]` | — | — | `rowgadt_eval.elm` |
| 138 | `rowgadt_evalbad` | `compile_error` | — | `escaping row equation` | — | — | `rowgadt_evalbad.elm` |
| 139 | `rowgadt_het` | `run` | `main` | `"hi3"` | — | — | `rowgadt_het.elm` |
| 140 | `rowgadt_noescape` | `compile_error` | — | `is rigid` | — | — | `rowgadt_noescape.elm` |
| 141 | `rowgadt_l3i` | `run` | `main` | `"3"` | — | — | `rowgadt_l3i.elm` |
| 142 | `rowgadt_l3ii` | `compile_error` | — | `cannot unify {k:a\| b} with {\| a}` | — | — | `rowgadt_l3ii.elm` |
| 143 | `rowgadt_l3iii` | `run` | `main` | `1` | — | — | `rowgadt_l3iii.elm` |
| 144 | `rowgadt_hget` | `compile_clean` | — | — | — | — | `rowgadt_hget.elm` |
| 145 | `rowgadt_hget_bare` | `compile_clean` | — | — | — | — | `rowgadt_hget_bare.elm` |
| 146 | `rowgadt_hget_escape` | `compile_error` | — | `escaping row equation` | — | — | `rowgadt_hget_escape.elm` |
| 147 | `rowgadt_hget_badhead` | `compile_error` | — | `is rigid` | — | — | `rowgadt_hget_badhead.elm` |
| 148 | `rowgadt_escape_launder` | `compile_error` | — | `escaping row equation` | — | — | `rowgadt_escape_launder.elm` |
| 149 | `rowgadt_escape_wildcard` | `compile_error` | — | `escaping row equation` | — | — | `rowgadt_escape_wildcard.elm` |
| 150 | `rowgadt_ce1_prealias` | `compile_error` | — | `escaping row equation` | — | — | `rowgadt_ce1_prealias.elm` |
| 151 | `rowgadt_shape_rebuild` | `compile_clean` | — | — | — | — | `rowgadt_shape_rebuild.elm` |
| 152 | `rowgadt_dup_rebuild` | `compile_clean` | — | — | — | — | `rowgadt_dup_rebuild.elm` |
| 153 | `rowgadt_dup_fewer` | `compile_error` | — | `cannot unify a with {x:Int\|` | — | — | `rowgadt_dup_fewer.elm` |
| 154 | `rowgadt_fsm` | `run` | `main` | `"open:42"` | — | — | `rowgadt_fsm.elm` |
| 155 | `rowgadt_fsm_bad` | `compile_error` | — | `missing field closed` | — | — | `rowgadt_fsm_bad.elm` |
| 156 | `rowgadt_fsm_narrow` | `compile_error` | — | `cannot be unified with {broken:a\| b}` | — | — | `rowgadt_fsm_narrow.elm` |
| 157 | `rowgadt_fsm_nested` | `run` | `main` | `"open:42"` | — | — | `rowgadt_fsm_nested.elm` |
| 158 | `rowgadt_fsm_nested_bad` | `compile_error` | — | `cannot be unified with {broken:a\| b}` | — | — | `rowgadt_fsm_nested_bad.elm` |
| 159 | `rowgadt_lvar` | `run` | `main` | `"(1 + x)"` | — | — | `rowgadt_lvar.elm` |
| 160 | `rowgadt_lvar_refuse` | `compile_error` | — | `is rigid` | — | — | `rowgadt_lvar_refuse.elm` |
| 161 | `labelget` | `run` | `main` | `"7:hi"` | — | — | `labelget.elm` |
| 162 | `labelname` | `stagehook` | `main` | `"x"` | `LabelGen.emit labelgen_gen` | — | `labelname.elm` |
| 163 | `labelnarrow` | `run` | `main` | `"7:42"` | — | — | `labelnarrow.elm` |
| 164 | `labelrefuse` | `compile_error` | — | `is a label variable here` | — | — | `labelrefuse.elm` |
| 165 | `labeluser_type` | `run` | `main` | `"5"` | — | — | `labeluser_type.elm` |
| 166 | `labeluser_ctor` | `run` | `main` | `"x:y"` | — | — | `labeluser_ctor.elm` |
| 167 | `adtgaps` | `compile_error` | — | `non-exhaustive case` | — | — | `adtgaps.elm` |
| 168 | `refutneg` | `compile_error` | — | `non-exhaustive case` | — | — | `refutneg.elm` |
| 169 | `refutpos` | `run` | `main` | `5` | — | — | `refutpos.elm` |
| 170 | `refutbare` | `compile_error` | — | `non-exhaustive case` | — | — | `refutbare.elm` |
| 171 | `rowgadt_ce2_barevar` | `compile_error` | — | `cannot unify Int with String` | — | — | `rowgadt_ce2_barevar.elm` |
| 172 | `rowgadt_ce2_plain` | `compile_error` | — | `cannot unify RowgadtCe2Plain.Expr with String` | — | — | `rowgadt_ce2_plain.elm` |
| 173 | `rowgadt_ce3_fieldalias` | `compile_error` | — | `type variable a is rigid` | — | — | `rowgadt_ce3_fieldalias.elm` |
| 174 | `rowgadt_ce3a_tuple` | `compile_error` | — | `infinite type` | — | — | `rowgadt_ce3a_tuple.elm` |
| 175 | `rowgadt_ce3b_prealias` | `compile_error` | — | `infinite type` | — | — | `rowgadt_ce3b_prealias.elm` |
| 176 | `rowgadt_ce3c_let` | `compile_error` | — | `infinite type` | — | — | `rowgadt_ce3c_let.elm` |
| 177 | `liftself` | `run` | `main` | `515` | — | — | `liftself.elm` |
| 178 | `liftmutual` | `run` | `main` | `42` | — | — | `liftmutual.elm` |
| 179 | `liftfirstclass` | `run` | `main` | `100` | — | — | `liftfirstclass.elm` |
| 180 | `liftshadow` | `run` | `main` | `13` | — | — | `liftshadow.elm` |
| 181 | `liftfwd` | `run` | `main` | `6` | — | — | `liftfwd.elm` |
| 182 | `liftfwdmix` | `run` | `main` | `11` | — | — | `liftfwdmix.elm` |
| 183 | `liftnested` | `run` | `main` | `1002` | — | — | `liftnested.elm` |
| 184 | `liftnestedtuple` | `run` | `main` | `1003` | — | — | `liftnestedtuple.elm` |
| 185 | `liftnestedfinal` | `run` | `main` | `1002` | — | — | `liftnestedfinal.elm` |
| 186 | `liftnestedrec` | `run` | `main` | `100` | — | — | `liftnestedrec.elm` |
| 187 | `liftdelegate` | `run` | `main` | `5` | — | — | `liftdelegate.elm` |
| 188 | `liftdelegmut` | `run` | `main` | `0` | — | — | `liftdelegmut.elm` |
| 189 | `liftprelude` | `run` | `main` | `7` | — | — | `liftprelude.elm` |
| 190 | `liftenclosing` | `run` | `main` | `100` | — | — | `liftenclosing.elm` |
| 191 | `liftseqcap` | `run` | `main` | `2` | — | — | `liftseqcap.elm` |
| 192 | `liftfwdback` | `run` | `main` | `6` | — | — | `liftfwdback.elm` |
| 193 | `liftcapconfl` | `run` | `main` | `51` | — | — | `liftcapconfl.elm` |
| 194 | `liftcapconfl2` | `run` | `main` | `51` | — | — | `liftcapconfl2.elm` |
| 195 | `liftmodfwd` | `run` | `main` | `999` | — | — | `liftmodfwd.elm` |
| 196 | `liftpreludefwd` | `run` | `main` | `2` | — | — | `liftpreludefwd.elm` |
| 197 | `liftprelfwdfn` | `run` | `main` | `1000` | — | — | `liftprelfwdfn.elm` |
| 198 | `liftstaycall` | `run` | `main` | `702` | — | — | `liftstaycall.elm` |
| 199 | `liftdisjoint` | `run` | `main` | `35` | — | — | `liftdisjoint.elm` |
| 200 | `liftvaluecycle` | `compile_error` | — | `unknown name: v` | — | — | `liftvaluecycle.elm` |
| 201 | `liftrefuse` | `compile_error` | — | `unknown name: a` | — | — | `liftrefuse.elm` |
| 202 | `liftstayfwd` | `run` | `main` | `999` | — | — | `liftstayfwd.elm` |
| 203 | `liftcycshadows` | `run` | `main` | `0` | — | — | `liftcycshadows.elm` |
| 204 | `liftrelaxleak` | `run` | `main` | `999` | — | — | `liftrelaxleak.elm` |
| 205 | `liftdisjointshadow` | `run` | `main` | `3` | — | — | `liftdisjointshadow.elm` |
| 206 | `natcalloverflow` | `natdepth` | `main` | `500500` | `1000 20000 100000` | — | `natcalloverflow.elm` |
| 207 | `intcorner` | `intproc` | `wrapmul` | `0\|0\|` | `1` | — | `intcorner.elm` |
| 208 | `intcorner` | `intproc` | `truncdiv` | `0\|-3\|` | `7` | — | `intcorner.elm` |
| 209 | `intcorner` | `intproc` | `divzero` | `1\|\|qbe-rt: division by zero: `// 0` has no i64 value` | `0` | — | `intcorner.elm` |
| 210 | `intcorner` | `intproc` | `minbyneg` | `1\|\|qbe-rt: division overflow: `INT64_MIN // -1` is 2^63, which is not an i64` | `1` | — | `intcorner.elm` |
| 211 | `intbig` | `intproc` | `maxi64` | `0\|9223372036854775807\|` | — | — | `intbig.elm` |
| 212 | `intbig` | `intproc` | `mini64` | `0\|-9223372036854775808\|` | — | — | `intbig.elm` |
| 213 | `intbig` | `intproc` | `above53` | `0\|9007199254740993\|` | — | — | `intbig.elm` |
| 214 | `intbig` | `intproc` | `bigmul` | `0\|1152921504606846975\|` | — | — | `intbig.elm` |
| 215 | `intbig` | `intproc` | `bigdiff` | `0\|1152921504606846976\|` | — | — | `intbig.elm` |
| 216 | `intbig` | `intproc` | `hexmax` | `0\|9223372036854775807\|` | — | — | `intbig.elm` |
| 217 | `intbig` | `intproc` | `patmatch` | `0\|1\|` | `9223372036854775807` | — | `intbig.elm` |
| 218 | `intbig` | `intproc` | `patmatch` | `0\|0\|` | `5` | — | `intbig.elm` |
| 219 | `inttoobigparse` | `intreject` | — | `parse error at row 16 column 5: integer literal `99999999999999999999` is out of range: this language's Int is a signed 64-bit integer` | — | — | `inttoobigparse.elm` |
| 220 | `inttoobig` | `intreject` | — | `integer literal `9223372036854775808` is out of range: it is the magnitude of INT64_MIN` | — | — | `inttoobig.elm` |
| 221 | `inttoobighex` | `intreject` | — | `integer literal `9223372036854775808` is out of range: it is the magnitude of INT64_MIN` | — | — | `inttoobighex.elm` |
| 222 | `boxfloat` | `intproc` | `boxadd` | `0\|1152921504606847000.0\|` | — | — | `boxfloat.elm` |
| 223 | `boxfloat` | `intproc` | `boxaddrev` | `0\|1152921504606847000.0\|` | — | — | `boxfloat.elm` |
| 224 | `boxfloat` | `intproc` | `boxbigsum` | `0\|11152921504606847000.0\|` | — | — | `boxfloat.elm` |
| 225 | `boxfloat` | `intproc` | `boxaddint` | `0\|2305843009213693953\|` | — | — | `boxfloat.elm` |
| 226 | `boxfloat` | `intproc` | `boxnegint` | `0\|-2305843009213693952\|` | — | — | `boxfloat.elm` |
| 227 | `boxfloat` | `intproc` | `boxnegbox` | `0\|-2305843009213693954\|` | — | — | `boxfloat.elm` |
| 228 | `cmpfast` | `intproc` | `ltfix` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 229 | `cmpfast` | `intproc` | `lefix` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 230 | `cmpfast` | `intproc` | `gtfix` | `0\|0\|` | `1` | — | `cmpfast.elm` |
| 231 | `cmpfast` | `intproc` | `gefix` | `0\|0\|` | `1` | — | `cmpfast.elm` |
| 232 | `cmpfast` | `intproc` | `boolgt` | `0\|false\|` | `1` | — | `cmpfast.elm` |
| 233 | `cmpfast` | `intproc` | `ltfloat` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 234 | `cmpfast` | `intproc` | `boxedlt` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 235 | `cmpfast` | `intproc` | `boxfix` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 236 | `cmpfast` | `intproc` | `nanlt` | `0\|0\|` | `1` | — | `cmpfast.elm` |
| 237 | `cmpfast` | `intproc` | `nanle` | `0\|0\|` | `1` | — | `cmpfast.elm` |
| 238 | `cmpfast` | `intproc` | `inflt` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 239 | `cmpfast` | `intproc` | `infge` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 240 | `s4w` | `intproc` | `main` | `0\|11111110110101\|` | `3` | — | `s4w.elm` |
| 241 | `s4w` | `intproc` | `bigLt` | `0\|true\|` | `1152921504606846976` | — | `s4w.elm` |
| 242 | `s4w` | `intproc` | `bigEq` | `0\|true\|` | `1152921504606846976` | — | `s4w.elm` |
| 243 | `s4w` | `intproc` | `bigEq2` | `0\|true\|` | `1152921504606846976 1152921504606846976` | — | `s4w.elm` |
| 244 | `s4w` | `intproc` | `bigGe` | `0\|true\|` | `1152921504606846976` | — | `s4w.elm` |
| 245 | `s4w` | `intproc` | `negBig` | `0\|true\|` | `-1152921504606846977` | — | `s4w.elm` |
| 246 | `s4w` | `intproc` | `wrapCmp` | `0\|false\|` | `9223372036854775807` | — | `s4w.elm` |
| 247 | `s4w` | `intproc` | `regDiv` | `0\|-3\|` | `0` | — | `s4w.elm` |
| 248 | `s4w` | `intproc` | `regMod` | `0\|1\|` | `0` | — | `s4w.elm` |
| 249 | `s4w` | `intproc` | `regNegDiv` | `0\|-3\|` | `0` | — | `s4w.elm` |
| 250 | `s4w` | `intproc` | `addp` | `0\|8\|` | `3 5` | — | `s4w.elm` |
| 251 | `s4w` | `intproc` | `addp` | `0\|-1\|` | `-4 3` | — | `s4w.elm` |
| 252 | `s4w` | `intproc` | `subp` | `0\|-2\|` | `3 5` | — | `s4w.elm` |
| 253 | `s4w` | `intproc` | `subp` | `0\|-1\|` | `-4 -3` | — | `s4w.elm` |
| 254 | `s4w` | `intproc` | `mulp` | `0\|42\|` | `6 7` | — | `s4w.elm` |
| 255 | `s4w` | `intproc` | `mulp` | `0\|-12\|` | `-3 4` | — | `s4w.elm` |
| 256 | `s4w` | `intproc` | `chain3` | `0\|6\|` | `1 2 3` | — | `s4w.elm` |
| 257 | `s4w` | `intproc` | `mixed` | `0\|15\|` | `2 3 4 1` | — | `s4w.elm` |
| 258 | `s4w` | `intproc` | `letTwice` | `0\|14\|` | `3 4` | — | `s4w.elm` |
| 259 | `s4w` | `intproc` | `letCall` | `0\|21\|` | `3 4` | — | `s4w.elm` |
| 260 | `s4w` | `intproc` | `letList` | `0\|14\|` | `3 4` | — | `s4w.elm` |
| 261 | `s4w` | `intproc` | `letCapture` | `0\|7\|` | `3 4` | — | `s4w.elm` |
| 262 | `s4w` | `intproc` | `letCase` | `0\|10\|` | `1 0` | — | `s4w.elm` |
| 263 | `s4w` | `intproc` | `letCase` | `0\|20\|` | `2 0` | — | `s4w.elm` |
| 264 | `s4w` | `intproc` | `appArm` | `0\|14\|` | `3 4` | — | `s4w.elm` |
| 265 | `s4w` | `intproc` | `appCtl` | `0\|7\|` | `3 4` | — | `s4w.elm` |
| 266 | `s4w` | `intproc` | `ovAdd` | `0\|1152921504606846976\|` | `1152921504606846975` | — | `s4w.elm` |
| 267 | `s4w` | `intproc` | `ovMul` | `0\|4611686018427387900\|` | `1152921504606846975` | — | `s4w.elm` |
| 268 | `s4w` | `intproc` | `ovSub` | `0\|-1152921504606846977\|` | `-1152921504606846976` | — | `s4w.elm` |
| 269 | `s4w` | `intproc` | `ovMax` | `0\|-9223372036854775808\|` | `9223372036854775807` | — | `s4w.elm` |
| 270 | `s4w` | `intproc` | `ovCell` | `0\|1152921504606846975\|` | `1152921504606846976` | — | `s4w.elm` |
| 271 | `s4w` | `intproc` | `ovRound` | `0\|1152921504606846975\|` | `1152921504606846975` | — | `s4w.elm` |
| 272 | `s4w` | `intproc` | `wrapAddCmp` | `0\|true\|` | `9223372036854775807` | — | `s4w.elm` |
| 273 | `intpow` | `intproc` | `powsmall` | `0\|1024\|` | — | — | `intpow.elm` |
| 274 | `intpow` | `intproc` | `powzero` | `0\|1\|` | — | — | `intpow.elm` |
| 275 | `intpow` | `intproc` | `powwrap` | `0\|0\|` | — | — | `intpow.elm` |
| 276 | `intpow` | `intproc` | `powbig` | `0\|4052555153018976267\|` | — | — | `intpow.elm` |
| 277 | `intpow` | `intproc` | `powneg` | `1\|\|qbe-rt: negative exponent: `^` requires an exponent >= 0` | `1` | — | `intpow.elm` |
| 278 | `floatkernel` | `intproc` | `sqrtt` | `0\|1.5\|` | — | — | `floatkernel.elm` |
| 279 | `floatkernel` | `intproc` | `sqrttwo` | `0\|1.4142135623730951\|` | — | — | `floatkernel.elm` |
| 280 | `floatkernel` | `intproc` | `logbasetwo` | `0\|10.0\|` | — | — | `floatkernel.elm` |
| 281 | `floatkernel` | `intproc` | `logbasten` | `0\|2.9999999999999996\|` | — | — | `floatkernel.elm` |
| 282 | `floatkernel` | `intproc` | `logbasee` | `0\|1.6094379124341003\|` | — | — | `floatkernel.elm` |
| 283 | `floatkernel` | `intproc` | `sint` | `0\|0.8414709848078965\|` | — | — | `floatkernel.elm` |
| 284 | `floatkernel` | `intproc` | `cost` | `0\|0.5403023058681398\|` | — | — | `floatkernel.elm` |
| 285 | `floatkernel` | `intproc` | `tant` | `0\|1.5574077246549023\|` | — | — | `floatkernel.elm` |
| 286 | `floatkernel` | `intproc` | `asint` | `0\|0.5235987755982989\|` | — | — | `floatkernel.elm` |
| 287 | `floatkernel` | `intproc` | `acost` | `0\|1.0471975511965979\|` | — | — | `floatkernel.elm` |
| 288 | `floatkernel` | `intproc` | `atant` | `0\|0.7853981633974483\|` | — | — | `floatkernel.elm` |
| 289 | `floatkernel` | `intproc` | `atan2t` | `0\|0.4636476090008061\|` | — | — | `floatkernel.elm` |
| 290 | `floatkernel` | `intproc` | `et` | `0\|2.718281828459045\|` | — | — | `floatkernel.elm` |
| 291 | `floatkernel` | `intproc` | `pit` | `0\|3.141592653589793\|` | — | — | `floatkernel.elm` |
| 292 | `floatkernel` | `intproc` | `degreet` | `0\|3.141592653589793\|` | — | — | `floatkernel.elm` |
| 293 | `floatkernel` | `intproc` | `degreet60` | `0\|1.0471975511965976\|` | — | — | `floatkernel.elm` |
| 294 | `floatkernel` | `intproc` | `radianst` | `0\|1.0\|` | — | — | `floatkernel.elm` |
| 295 | `floatkernel` | `intproc` | `turnst` | `0\|3.141592653589793\|` | — | — | `floatkernel.elm` |
| 296 | `floatkernel` | `intproc` | `roundt` | `0\|3\|` | — | — | `floatkernel.elm` |
| 297 | `floatkernel` | `intproc` | `roundneg` | `0\|-2\|` | — | — | `floatkernel.elm` |
| 298 | `floatkernel` | `intproc` | `roundez` | `0\|0\|` | — | — | `floatkernel.elm` |
| 299 | `floatkernel` | `intproc` | `roundhalf` | `0\|0\|` | — | — | `floatkernel.elm` |
| 300 | `floatkernel` | `intproc` | `floort` | `0\|2\|` | — | — | `floatkernel.elm` |
| 301 | `floatkernel` | `intproc` | `floorneg` | `0\|-3\|` | — | — | `floatkernel.elm` |
| 302 | `floatkernel` | `intproc` | `ceilt` | `0\|3\|` | — | — | `floatkernel.elm` |
| 303 | `floatkernel` | `intproc` | `ceilneg` | `0\|-2\|` | — | — | `floatkernel.elm` |
| 304 | `floatkernel` | `intproc` | `trunct` | `0\|2\|` | — | — | `floatkernel.elm` |
| 305 | `floatkernel` | `intproc` | `truncneg` | `0\|-2\|` | — | — | `floatkernel.elm` |
| 306 | `floatkernel` | `intproc` | `isnansq` | `0\|1\|` | — | — | `floatkernel.elm` |
| 307 | `floatkernel` | `intproc` | `isnanplain` | `0\|0\|` | — | — | `floatkernel.elm` |
| 308 | `floatkernel` | `intproc` | `isnannull` | `0\|1\|` | — | — | `floatkernel.elm` |
| 309 | `floatkernel` | `intproc` | `isinft` | `0\|1\|` | — | — | `floatkernel.elm` |
| 310 | `floatkernel` | `intproc` | `isinfplain` | `0\|0\|` | — | — | `floatkernel.elm` |
| 311 | `floatkernel` | `intproc` | `roundnan` | `1\|\|qbe-rt: round: NaN or Infinity has no Int value` | — | — | `floatkernel.elm` |
| 312 | `floatkernel` | `intproc` | `floorinf` | `1\|\|qbe-rt: floor: NaN or Infinity has no Int value` | — | — | `floatkernel.elm` |
| 313 | `floatkernel` | `intproc` | `ceilinf` | `1\|\|qbe-rt: ceiling: NaN or Infinity has no Int value` | — | — | `floatkernel.elm` |
| 314 | `floatkernel` | `intproc` | `truncinf` | `1\|\|qbe-rt: truncate: NaN or Infinity has no Int value` | — | — | `floatkernel.elm` |
| 315 | `letstar` | `letrow` | `main` | `42` | — | — | `letstar.elm` |
| 316 | `letstar` | `letrow` | `andplus` | `42` | — | — | `letstar.elm` |
| 317 | `letstar` | `letrow` | `shortcircuit` | `-1` | — | — | `letstar.elm` |
| 318 | `letstar_res` | `letrow` | `main` | `42` | — | — | `letstar_res.elm` |
| 319 | `letstar_res` | `letrow` | `andplus` | `42` | — | — | `letstar_res.elm` |
| 320 | `letstar_res` | `letrow` | `shortcircuit` | `-1` | — | — | `letstar_res.elm` |
| 321 | `letstar_nobind` | `intreject` | — | `type error at 11:5: unknown name: andThen` | — | — | `letstar_nobind.elm` |
| 322 | `letstar_mixed` | `intreject` | — | `cannot unify Prelude.Maybe number with Prelude.Result` | — | — | `letstar_mixed.elm` |
| 323 | `letstar_ambig` | `intreject` | — | `is imported via `exposing` from two different modules: Maybe and Result` | — | — | `letstar_ambig.elm` |
| 324 | `letstar_three` | `intreject` | — | ``let+` takes exactly two bindings` | — | — | `letstar_three.elm` |
| 325 | `stageemit` | `stagerow` | `main` | `"hello, world!"` | — | — | `stageemit.elm` |
| 326 | `stagegen` | `stagerow` | `main` | `"module StageEmit exposing (main)\n\nmain : String\nmain = "hello, world!"\n"` | — | — | `stagegen.elm` |
| 327 | `stagewords` | `stagerow` | `main` | `"dot.sep 2 and bob"` | — | — | `stagewords.elm` |
| 328 | `stagewords` | `stagerow` | `blank` | `""` | — | — | `stagewords.elm` |
| 329 | `stageemit` | `stagesame` | — | `stagegen.module` | — | — | `stageemit.elm` |
| 330 | `stagenoq` | `intreject` | — | `a splice `.~e.` is only valid inside a quote` | — | — | `stagenoq.elm` |
| 331 | `stageopen` | `intreject` | — | `unterminated quote: the template must be closed with `>.`` | — | — | `stageopen.elm` |
| 332 | `stagensp` | `stagereject` | — | `cannot unify number with String` | — | — | `stagensp.elm` |
| 333 | `typedquote_clean` | `stagerow` | `main` | `"40 + 2"` | — | — | `typedquote_clean.elm` |
| 334 | `typedquote_mini` | `stagerow` | `main` | `"(n) + ((n) + (n))"` | — | — | `typedquote_mini.elm` |
| 335 | `typedquote_residual` | `stagerow` | `main` | `"(1) + ((2) + (3))"` | — | — | `typedquote_residual.elm` |
| 336 | `typedquote_escape` | `stagereject` | — | `CodeResult tier_R` | — | — | `typedquote_escape.elm` |
| 337 | `typedquote_badbody` | `stagereject` | — | `cannot unify number with String` | — | — | `typedquote_badbody.elm` |
| 338 | `typedquote_badsplice` | `stagereject` | — | `cannot unify number with Code` | — | — | `typedquote_badsplice.elm` |
| 339 | `typedquote_notstring` | `stagereject` | — | `cannot unify Code {} Int with String` | — | — | `typedquote_notstring.elm` |
| 340 | `typedquote_binder_unchecked` | `stagereject` | — | `cannot unify a -> number with Int` | — | — | `typedquote_binder_unchecked.elm` |
| 341 | `typedquote_openrender` | `stagereject` | — | `open code cannot be rendered: bind x first` | — | — | `typedquote_openrender.elm` |
| 342 | `typedquote_labelref_rigid` | `stagereject` | — | `a label reference needs its label in the code` | — | — | `typedquote_labelref_rigid.elm` |
| 343 | `typedquote_binder_wronglabel` | `stagereject` | — | `a label binder must name a label the code` | — | — | `typedquote_binder_wronglabel.elm` |
| 344 | `typedquote_binder_dup` | `stagereject` | — | `a label binder must name a label the code` | — | — | `typedquote_binder_dup.elm` |
| 345 | `typedquote_binder_open` | `stagereject` | — | `open code cannot be rendered: bind y first` | — | — | `typedquote_binder_open.elm` |
| 346 | `typedquote_binder_escape` | `stagereject` | — | `escaping row equation` | — | — | `typedquote_binder_escape.elm` |
| 347 | `typedquote_binder_branch` | `stagereject` | — | `escaping row equation` | — | — | `typedquote_binder_branch.elm` |
| 348 | `typedquote_binder_badname` | `stagereject` | — | `a label binder` | — | — | `typedquote_binder_badname.elm` |
| 349 | `typedquote_binder_ok` | `stagerow` | `main` | `"(\\x -> x + 1)"` | — | — | `typedquote_binder_ok.elm` |
| 350 | `typedquote_ref_merge` | `stagerow` | `main` | `"(\\x -> (\\y -> x + y))"` | — | — | `typedquote_ref_merge.elm` |
| 351 | `typedquote_binder_alias` | `stagerow` | `main` | `"(\\q -> q)"` | — | — | `typedquote_binder_alias.elm` |
| 352 | `d3row` | `d3row` | `main` | `15` | — | — | `d3row.elm` |
| 353 | `labelenvget` | `labelenvget` | `main` | `"52"` | — | — | `labelenvget.elm` |
| 354 | `labelenv_noeq` | `intreject` | — | `is rigid (from the signature) and cannot be unified with {a:b\| c}` | — | — | `labelenv_noeq.elm` |
| 355 | `labelenv_absorb` | `intreject` | — | `cannot be unified with {a:Int\| b}` | — | — | `labelenv_absorb.elm` |
| 356 | `labelenv_leak` | `intreject` | — | `cannot be unified with {a:Int\| b}` | — | — | `labelenv_leak.elm` |
| 357 | `labelenv_wildcard` | `intreject` | — | `cannot be unified with {a:Int\| b}` | — | — | `labelenv_wildcard.elm` |
| 358 | `labelenv_twolabels` | `intreject` | — | `cannot be unified with {a:Int\| b}` | — | — | `labelenv_twolabels.elm` |
| 359 | `labelenv_krow` | `intreject` | — | `cannot be unified with {y:Int\| a}` | — | — | `labelenv_krow.elm` |
| 360 | `labelenv_quote` | `stagereject` | — | `CodeResult tier_R` | — | — | `labelenv_quote.elm` |
| 361 | `rank2_id` | `rank2_id` | `main` | `"1\|x"` | — | — | `rank2_id.elm` |
| 362 | `rank2_spec` | `rank2_spec` | `main` | `"1\|x"` | — | — | `rank2_spec.elm` |
| 363 | `rank2_nested` | `rank2_nested` | `main` | `2` | — | — | `rank2_nested.elm` |
| 364 | `rank2_rigid_neg` | `elmerr` | — | `cannot unify number with a` | — | — | `rank2_rigid_neg.elm` |
| 365 | `rank2_branch_neg` | `elmerr` | — | `is rigid (from the signature) and cannot be unified with {x:a\| b}` | — | — | `rank2_branch_neg.elm` |
| 366 | `rank2_escape_neg` | `elmerr` | — | `the polymorphic argument's type variable escapes its argument` | — | — | `rank2_escape_neg.elm` |
| 367 | `rank2_posrefuse` | `elmerr` | — | `a `type` binder is allowed only in a function's argument position` | — | — | `rank2_posrefuse.elm` |
| 368 | `rank2_shadow` | `elmerr` | — | `a nested `type` binder may not reuse a name that is used elsewhere in the same annotation (no shadowing)` | — | — | `rank2_shadow.elm` |
| 369 | `rank2_alpha` | `rank2_alpha` | `main` | `1` | — | — | `rank2_alpha.elm` |
| 370 | `rank2_aliasfield` | `elmerr` | — | `a `type` binder is allowed only in a function's argument position` | — | — | `rank2_aliasfield.elm` |
| 371 | `rank2_handler` | `rank2_handler` | `main` | `"/sum=(1 + 2)=>3;/greet=(<hi> ++ <!>)=>hi!;"` | — | — | `Handler.elm` |
| 372 | `rank2_flagship` | `rank2_flagship` | `main` | `"(1 + 2)\|(if (1 < 2) then 10 else 20)\|((1 + 2) < 4)\|(\\x -> (x + 3))"` | — | — | `StagedRank2.elm` |
| 373 | `rank2_openbinder_neg` | `elmerr` | — | `open code cannot be rendered: bind x first` | — | — | `rank2_openbinder_neg.elm` |
| 374 | `rank2_render_name` | `rank2_render_name` | `main` | `"2;1;0\|<hi>"` | — | — | `rank2_render_name.elm` |
| 375 | `letgen_rigid_launder` | `intreject` | — | `cannot unify number with a` | — | — | `letgen_rigid_launder.elm` |
| 376 | `letgen_alias_launder` | `intreject` | — | `cannot unify Int with String` | — | — | `letgen_alias_launder.elm` |
| 377 | `stagehook_main` | `stagehook` | `main` | `"20:30:0"` | `StageHookGen.emit stagehook_gen` | — | `stagehook_main.elm` |
| 378 | `stagehook_main` | `stagehooktwin` | `main` | `"20:30:0"` | — | — | `stagehook_main.elm` |
| 379 | `stagehook_main` | `stagetext` | `main` | `stagehookspec` | `StageHookGen.emit stagehook_gen` | — | `stagehook_main.elm` |
| 380 | `stagehook_main` | `stagedet` | `main` | `stagehookspec` | `StageHookGen.emit stagehook_gen` | — | `stagehook_main.elm` |
| 381 | `stagehook_bad` | `stagerefuse` | — | `type error at 4:1: cannot unify String with Int` | — | — | `stagehook_bad.elm` |
| 382 | `stagehook_nomod` | `stagerefuse` | — | `declares no `module <Name>` header` | — | — | `stagehook_nomod.elm` |
| 383 | `m1_stage` | `stagetypes` | `main` | `m1_stage` | `StageHookGen.emit stagehook_gen` | — | `m1_stage.elm` |
| 384 | `stagedinterp_main` | `stagedinterp` | `main` | `"3:10:7:104:9:true:512256000"` | — | — | `StagedMain.elm` |
| 385 | `stagedinterp_main` | `stagedinterptwin` | `main` | `"3:10:7:104:9:true:512256000"` | — | — | `StagedTwin.elm` |
| 386 | `stagedinterp_main` | `stagedinterpdet` | `main` | `StagedEmit` | — | — | `StagedMain.elm` |
| 387 | `stagedinterp_main` | `stageinterptext` | `main` | `StagedEmit` | `StagedEmit stagedinterp.module` | — | `StagedMain.elm` |
| 388 | `stagedtyped_main` | `stagedtyped` | `main` | `"3:10:7:104:9:true:512256000"` | — | — | `StagedTypedMain.elm` |
| 389 | `stagedtyped_main` | `stagedtypedtext` | `main` | `StagedTypedEmit` | `text StagedTypedEmit stagedtyped.module` | — | `StagedTypedMain.elm` |
| 390 | `stagedtyped_main` | `stagedtypeddet` | `main` | `StagedTypedEmit` | `det StagedTypedEmit` | — | `StagedTypedMain.elm` |
| 391 | `stagedtyped_oracle` | `stagedtypedoracle` | `main` | `"p1=ok:p2=ok:pb=ok:p3=ok:p4=ok:p5=ok:bench=ok"` | — | — | `StagedTypedOracle.elm` |
| 392 | `stagedtyped_open` | `stagedtypedopen` | — | `code cannot be rendered: bind x first` | `open code cannot be rendered: bind x first` | — | `StagedTypedMain.elm` |
| 393 | `links_main` | `linkstab` | `main` | `"/user/42\|user=/user/42=>42;search=/search/q/cat=>cat;"` | — | — | `LinksMain.elm` |
| 394 | `links_emit_text` | `linkstab` | `main` | `main` | `text LinksEmit links_emit.module` | — | `LinksMain.elm` |
| 395 | `links_det` | `linkstab` | `main` | `main` | `det LinksEmit` | — | `LinksMain.elm` |
| 396 | `links_oracle` | `linkstab` | `main` | `"user=ok:search=ok:link=ok"` | — | — | `LinksOracle.elm` |
| 397 | `links_mismatch` | `linkstab` | `main` | — | `refuse missing field user` | — | `links_mismatch.elm` |
| 398 | `links_notlist` | `linkstab` | `main` | — | `refuse cannot unify number with` | — | `links_notlist.elm` |
| 399 | `links_dup` | `linkstab` | `main` | — | `refuse a record field label must be defined once: `user` is defined twice` | — | `links_dup.elm` |
| 400 | `links_openrender` | `stagereject` | — | `open code cannot be rendered: bind n first` | — | — | `links_openrender.elm` |
| 401 | `links_rigid` | `stagereject` | — | `type variable a is rigid (from the signature) and cannot be unified with String` | — | — | `links_rigid.elm` |
| 402 | `router_app` | `routerstab` | `main` | `"user 42\|index\|2"` | `app` | — | `App.elm` |
| 403 | `router_types` | `routerstab` | `main` | `router_types` | `types` | — | `App.elm` |
| 404 | `router_main` | `routerstab` | `main` | `"user 42\|404\|user 42"` | `main` | — | `App.elm` |
| 405 | `router_emit_text` | `routerstab` | `main` | `main` | `text RouterEmit router_emit.module` | — | `App.elm` |
| 406 | `router_oracle` | `routerstab` | `main` | `"user=ok:index=ok:miss=ok:table=ok"` | `oracle` | — | `App.elm` |
| 407 | `router_det` | `routerstab` | `main` | `main` | `det RouterEmit` | — | `App.elm` |
| 408 | `router_mismatch` | `routerstab` | `main` | `main` | `refuse router_mismatch.elm unknown name: handleUserz` | — | `App.elm` |
| 409 | `router_badparam` | `routerstab` | `main` | `main` | `refuse1 router_badparam.elm cannot be written as a module` | — | `App.elm` |
| 410 | `router_duplabel` | `routerstab` | `main` | `main` | `refuse router_duplabel.elm a record field label must be defined once: `user` is defined twice` | — | `App.elm` |
| 411 | `letstar` | `expandrow` | — | `expected/letstar.txt` | — | — | `letstar.elm` |
| 412 | `argument` | `expandrow` | — | `expected/argument.txt` | — | — | `argument.elm` |
| 413 | `nesting` | `expandrow` | — | `expected/nesting.txt` | — | — | `nesting.elm` |
| 414 | `letplus` | `expandrow` | — | `expected/letplus.txt` | — | — | `letplus.elm` |
| 415 | `quotes` | `expandrow` | — | `expected/quotes.txt` | — | — | `quotes.elm` |
| 416 | `noedits` | `expandrow` | — | `expected/noedits.txt` | — | — | `noedits.elm` |
| 417 | `hole_synth_adt` | `holerow` | `main` | `"red"` | — | — | `hole_synth_adt.elm` |
| 418 | `hole_synth_record` | `holerow` | `main` | `"\|0"` | — | — | `hole_synth_record.elm` |
| 419 | `hole_synth_fun` | `holerow` | `main` | `0` | — | — | `hole_synth_fun.elm` |
| 420 | `hole_synth_deep` | `holerow` | `main` | `"0\|0"` | — | — | `hole_synth_deep.elm` |
| 421 | `hole_synth_value` | `holerow` | `main` | `0` | — | — | `hole_synth_value.elm` |
| 422 | `hole_unchecked` | `elmerr` | — | `cannot synthesize a term for a hole whose type is not determined by its context` | — | — | `hole_unchecked.elm` |
| 423 | `hole_undetermined` | `elmerr` | — | `cannot synthesize a term for a hole whose type is not determined by its context` | — | — | `hole_undetermined.elm` |
| 424 | `hole_rigid` | `elmerr` | — | `cannot synthesize a term at the rigid type variable` | — | — | `hole_rigid.elm` |
| 425 | `hole_toodeep` | `elmerr` | — | `cannot synthesize a term of type HoleToodeep.L1 after depth 3 - candidates tried: MkL1/1` | — | — | `hole_toodeep.elm` |
| 426 | `hole_never` | `elmerr` | — | `cannot synthesize a term of type Never after depth 3 - candidates tried: (none)` | — | — | `hole_never.elm` |
| 427 | `hole_quote` | `stagereject` | — | `a synthesis hole inside a quote is not supported yet (holesynth U2)` | — | — | `hole_quote.elm` |
| 428 | `hole_toodeep` | `m3row` | `main` | `0` | — | — | `hole_toodeep.elm` |
| 429 | `m3_refuse` | `m3reject` | — | ` + model: 0` | — | — | `m3_refuse.elm` |
| 430 | `hole_toodeep` | `m3det` | `main` | — | — | — | `hole_toodeep.elm` |
| 431 | `hole_rigid` | `m3reject` | — | `cannot synthesize a term at the rigid type variable` | — | — | `hole_rigid.elm` |
| 432 | `hole_undetermined` | `m3reject` | — | `cannot synthesize a term for a hole whose type is not determined by its context` | — | — | `hole_undetermined.elm` |
| 433 | `hole_toodeep` | `m3rdet` | `main` | — | — | — | `hole_toodeep.elm` |
| 434 | `m3_refuse` | `m3k` | — | — | — | — | `m3_refuse.elm` |
| 435 | `m3_refuse` | `m3seed` | — | — | — | — | `m3_refuse.elm` |
| 436 | `m3_refuse` | `m3bad` | — | — | — | — | `m3_refuse.elm` |
| 437 | `m3bench` | `m3bench` | — | — | — | — | — |
| 438 | `m1_handler` | `holerow` | `main` | `"x"` | — | — | `m1_handler.elm` |
| 439 | `m1_multifield` | `holerow` | `main` | `"ab"` | — | — | `m1_multifield.elm` |
| 440 | `m1_nested` | `holerow` | `main` | `"deep"` | — | — | `m1_nested.elm` |
| 441 | `m1_undetermined` | `elmerr` | — | `an annotation hole `_` is not determined by its definition's demands` | — | — | `m1_undetermined.elm` |
| 442 | `m1_rigid` | `elmerr` | — | `an annotation hole `_` cannot be closed over a shape containing a rigid type variable` | — | — | `m1_rigid.elm` |
| 443 | `m1_nonrow` | `elmerr` | — | `an annotation hole `_` was constrained to a type that is not a record row` | — | — | `m1_nonrow.elm` |
| 444 | `m1_twohole` | `elmerr` | — | `two annotation holes `_` would share a row; the interaction is refused` | — | — | `m1_twohole.elm` |
| 445 | `m1_conflicting` | `elmerr` | — | `cannot unify Int with String` | — | — | `m1_conflicting.elm` |
| 446 | `m1_extra_field` | `elmerr` | — | `missing field extra` | — | — | `m1_extra_field.elm` |
| 447 | `m1_unchecked` | `elmerr` | — | `an annotation hole `_` is not closed yet (M1 U2)` | — | — | `m1_unchecked.elm` |
| 448 | `dupfield` | `elmerr` | — | `a record field label must be defined once: `user` is defined twice` | — | — | `dupfield.elm` |
| 449 | `dupinsert` | `elmerr` | — | `a record field label must be defined once: `x` is defined twice` | — | — | `dupinsert.elm` |
| 450 | `adtcase` | `jsrun` | `main` | `13` | — | — | `adtcase.elm` |
| 451 | `adteval` | `jsrun` | `main` | `20` | — | — | `adteval.elm` |
| 452 | `appendres` | `jsrun` | `main` | `5` | — | — | `appendres.elm` |
| 453 | `applytwice` | `jsrun` | `main` | `12` | — | — | `applytwice.elm` |
| 454 | `arraybasic` | `jsrun` | `main` | `20799` | — | — | `arraybasic.elm` |
| 455 | `arraystress` | `jsrun` | `main` | `7947531` | — | — | `arraystress.elm` |
| 456 | `biglist` | `jsrun` | `main` | `2003000` | — | — | `biglist.elm` |
| 457 | `bitwise` | `jsrun` | `main` | `446` | — | — | `bitwise.elm` |
| 458 | `boolcase` | `jsrun` | `main` | `0` | — | — | `boolcase.elm` |
| 459 | `closure` | `jsrun` | `main` | `8` | — | — | `closure.elm` |
| 460 | `cmporder` | `jsrun` | `main` | `"LT GT EQ LT EQ LT GT EQ LT EQ LT EQ GT LT EQ LT LT EQ"` | — | — | `cmporder.elm` |
| 461 | `const` | `jsrun` | `answer` | `42` | — | — | `const.elm` |
| 462 | `countcase` | `jsrun` | `main` | `0` | — | — | `countcase.elm` |
| 463 | `crossref` | `jsrun` | `main` | `42` | — | — | `crossref.elm` |
| 464 | `curry` | `jsrun` | `main` | `3` | — | — | `curry.elm` |
| 465 | `d3row` | `jsrun` | `main` | `15` | — | — | `d3row.elm` |
| 466 | `dictbasic` | `jsrun` | `main` | `-1956` | — | — | `dictbasic.elm` |
| 467 | `dictstress` | `jsrun` | `main` | `1533354` | — | — | `dictstress.elm` |
| 468 | `div` | `jsrun` | `main` | `14` | — | — | `div.elm` |
| 469 | `eqlist` | `jsrun` | `main` | `true` | — | — | `eqlist.elm` |
| 470 | `extrec` | `jsrun` | `main` | `29` | — | — | `extrec.elm` |
| 471 | `floatcmp` | `jsrun` | `main` | `true` | — | — | `floatcmp.elm` |
| 472 | `floatdiv` | `jsrun` | `main` | `3.5` | — | — | `floatdiv.elm` |
| 473 | `floatineq` | `jsrun` | `main` | `true` | — | — | `floatineq.elm` |
| 474 | `floatmix` | `jsrun` | `main` | `3.5` | — | — | `floatmix.elm` |
| 475 | `floatpartial` | `jsrun` | `main` | `3.5` | — | — | `floatpartial.elm` |
| 476 | `hole_synth_adt` | `jsrun` | `main` | `"red"` | — | — | `hole_synth_adt.elm` |
| 477 | `hole_synth_deep` | `jsrun` | `main` | `"0\|0"` | — | — | `hole_synth_deep.elm` |
| 478 | `hole_synth_fun` | `jsrun` | `main` | `0` | — | — | `hole_synth_fun.elm` |
| 479 | `hole_synth_record` | `jsrun` | `main` | `"\|0"` | — | — | `hole_synth_record.elm` |
| 480 | `hole_synth_value` | `jsrun` | `main` | `0` | — | — | `hole_synth_value.elm` |
| 481 | `insrec` | `jsrun` | `main` | `105` | — | — | `insrec.elm` |
| 482 | `labelnarrow` | `jsrun` | `main` | `"7:42"` | — | — | `labelnarrow.elm` |
| 483 | `labeluser_ctor` | `jsrun` | `main` | `"x:y"` | — | — | `labeluser_ctor.elm` |
| 484 | `labeluser_type` | `jsrun` | `main` | `"5"` | — | — | `labeluser_type.elm` |
| 485 | `letcase` | `jsrun` | `main` | `4` | — | — | `letcase.elm` |
| 486 | `letclosure` | `jsrun` | `main` | `18` | — | — | `letclosure.elm` |
| 487 | `letdeeprec` | `jsrun` | `main` | `20000` | — | — | `letdeeprec.elm` |
| 488 | `letread` | `jsrun` | `main` | `-1` | — | — | `letread.elm` |
| 489 | `letstar` | `jsrun` | `andplus` | `42` | — | — | `letstar.elm` |
| 490 | `letstar` | `jsrun` | `main` | `42` | — | — | `letstar.elm` |
| 491 | `letstar` | `jsrun` | `shortcircuit` | `-1` | — | — | `letstar.elm` |
| 492 | `letstar_res` | `jsrun` | `andplus` | `42` | — | — | `letstar_res.elm` |
| 493 | `letstar_res` | `jsrun` | `main` | `42` | — | — | `letstar_res.elm` |
| 494 | `letstar_res` | `jsrun` | `shortcircuit` | `-1` | — | — | `letstar_res.elm` |
| 495 | `lexselftail` | `jsrun` | `main` | `500500` | — | — | `lexselftail.elm` |
| 496 | `liftcapconfl` | `jsrun` | `main` | `51` | — | — | `liftcapconfl.elm` |
| 497 | `liftcapconfl2` | `jsrun` | `main` | `51` | — | — | `liftcapconfl2.elm` |
| 498 | `liftcycshadows` | `jsrun` | `main` | `0` | — | — | `liftcycshadows.elm` |
| 499 | `liftdelegate` | `jsrun` | `main` | `5` | — | — | `liftdelegate.elm` |
| 500 | `liftdelegmut` | `jsrun` | `main` | `0` | — | — | `liftdelegmut.elm` |
| 501 | `liftdisjoint` | `jsrun` | `main` | `35` | — | — | `liftdisjoint.elm` |
| 502 | `liftdisjointshadow` | `jsrun` | `main` | `3` | — | — | `liftdisjointshadow.elm` |
| 503 | `liftenclosing` | `jsrun` | `main` | `100` | — | — | `liftenclosing.elm` |
| 504 | `liftfirstclass` | `jsrun` | `main` | `100` | — | — | `liftfirstclass.elm` |
| 505 | `liftfwd` | `jsrun` | `main` | `6` | — | — | `liftfwd.elm` |
| 506 | `liftfwdback` | `jsrun` | `main` | `6` | — | — | `liftfwdback.elm` |
| 507 | `liftfwdmix` | `jsrun` | `main` | `11` | — | — | `liftfwdmix.elm` |
| 508 | `liftmodfwd` | `jsrun` | `main` | `999` | — | — | `liftmodfwd.elm` |
| 509 | `liftmutual` | `jsrun` | `main` | `42` | — | — | `liftmutual.elm` |
| 510 | `liftnested` | `jsrun` | `main` | `1002` | — | — | `liftnested.elm` |
| 511 | `liftnestedfinal` | `jsrun` | `main` | `1002` | — | — | `liftnestedfinal.elm` |
| 512 | `liftnestedrec` | `jsrun` | `main` | `100` | — | — | `liftnestedrec.elm` |
| 513 | `liftnestedtuple` | `jsrun` | `main` | `1003` | — | — | `liftnestedtuple.elm` |
| 514 | `liftprelfwdfn` | `jsrun` | `main` | `1000` | — | — | `liftprelfwdfn.elm` |
| 515 | `liftprelude` | `jsrun` | `main` | `7` | — | — | `liftprelude.elm` |
| 516 | `liftpreludefwd` | `jsrun` | `main` | `2` | — | — | `liftpreludefwd.elm` |
| 517 | `liftrelaxleak` | `jsrun` | `main` | `999` | — | — | `liftrelaxleak.elm` |
| 518 | `liftself` | `jsrun` | `main` | `515` | — | — | `liftself.elm` |
| 519 | `liftseqcap` | `jsrun` | `main` | `2` | — | — | `liftseqcap.elm` |
| 520 | `liftshadow` | `jsrun` | `main` | `13` | — | — | `liftshadow.elm` |
| 521 | `liftstaycall` | `jsrun` | `main` | `702` | — | — | `liftstaycall.elm` |
| 522 | `liftstayfwd` | `jsrun` | `main` | `999` | — | — | `liftstayfwd.elm` |
| 523 | `listcase` | `jsrun` | `main` | `15` | — | — | `listcase.elm` |
| 524 | `m1_handler` | `jsrun` | `main` | `"x"` | — | — | `m1_handler.elm` |
| 525 | `m1_multifield` | `jsrun` | `main` | `"ab"` | — | — | `m1_multifield.elm` |
| 526 | `m1_nested` | `jsrun` | `main` | `"deep"` | — | — | `m1_nested.elm` |
| 527 | `mxint` | `jsrun` | `main` | `175` | — | — | `mxint.elm` |
| 528 | `mxstring` | `jsrun` | `main` | `"2:Ann, Bo\|Hi Ann!"` | — | — | `mxstring.elm` |
| 529 | `nested` | `jsrun` | `main` | `7` | — | — | `nested.elm` |
| 530 | `opvalue` | `jsrun` | `main` | `3` | — | — | `opvalue.elm` |
| 531 | `overapply` | `jsrun` | `main` | `10` | — | — | `overapply.elm` |
| 532 | `p2pad` | `jsrun` | `main` | `"11111111111111\|========================================\|    ab\|ab    "` | — | — | `p2pad.elm` |
| 533 | `partial` | `jsrun` | `main` | `8` | — | — | `partial.elm` |
| 534 | `patterns` | `jsrun` | `main` | `1151` | — | — | `patterns.elm` |
| 535 | `rank2_alpha` | `jsrun` | `main` | `1` | — | — | `rank2_alpha.elm` |
| 536 | `rank2_flagship` | `jsrun` | `main` | `"(1 + 2)\|(if (1 < 2) then 10 else 20)\|((1 + 2) < 4)\|(\\x -> (x + 3))"` | — | — | `StagedRank2.elm` |
| 537 | `rank2_handler` | `jsrun` | `main` | `"/sum=(1 + 2)=>3;/greet=(<hi> ++ <!>)=>hi!;"` | — | — | `Handler.elm` |
| 538 | `rank2_id` | `jsrun` | `main` | `"1\|x"` | — | — | `rank2_id.elm` |
| 539 | `rank2_nested` | `jsrun` | `main` | `2` | — | — | `rank2_nested.elm` |
| 540 | `rank2_render_name` | `jsrun` | `main` | `"2;1;0\|<hi>"` | — | — | `rank2_render_name.elm` |
| 541 | `rank2_spec` | `jsrun` | `main` | `"1\|x"` | — | — | `rank2_spec.elm` |
| 542 | `recalias` | `jsrun` | `main` | `33` | — | — | `recalias.elm` |
| 543 | `records` | `jsrun` | `main` | `40` | — | — | `records.elm` |
| 544 | `refutpos` | `jsrun` | `main` | `5` | — | — | `refutpos.elm` |
| 545 | `resultmaybe` | `jsrun` | `main` | `"42 7 12 N 1 0 7 N 123 O42 E 9 5 O42 E E4 77 N O8 E 1 0 O6"` | — | — | `resultmaybe.elm` |
| 546 | `rowgadt_eval` | `jsrun` | `main` | `[cons 1 . true]` | — | — | `rowgadt_eval.elm` |
| 547 | `rowgadt_fsm` | `jsrun` | `main` | `"open:42"` | — | — | `rowgadt_fsm.elm` |
| 548 | `rowgadt_fsm_nested` | `jsrun` | `main` | `"open:42"` | — | — | `rowgadt_fsm_nested.elm` |
| 549 | `rowgadt_het` | `jsrun` | `main` | `"hi3"` | — | — | `rowgadt_het.elm` |
| 550 | `rowgadt_l3i` | `jsrun` | `main` | `"3"` | — | — | `rowgadt_l3i.elm` |
| 551 | `rowgadt_l3iii` | `jsrun` | `main` | `1` | — | — | `rowgadt_l3iii.elm` |
| 552 | `rowgadt_lvar` | `jsrun` | `main` | `"(1 + x)"` | — | — | `rowgadt_lvar.elm` |
| 553 | `rowpoly` | `jsrun` | `main` | `34` | — | — | `rowpoly.elm` |
| 554 | `rtl1` | `jsrun` | `main` | `7` | — | — | `rtl1.elm` |
| 555 | `rtl2` | `jsrun` | `main` | `-7` | — | — | `rtl2.elm` |
| 556 | `scopedup` | `jsrun` | `main` | `17` | — | — | `scopedup.elm` |
| 557 | `selfqual` | `jsrun` | `main` | `42` | — | — | `selfqual.elm` |
| 558 | `setops` | `jsrun` | `main` | `168` | — | — | `setops.elm` |
| 559 | `shortcircuit` | `jsrun` | `main` | `1` | — | — | `shortcircuit.elm` |
| 560 | `stageemit` | `jsrun` | `main` | `"hello, world!"` | — | — | `stageemit.elm` |
| 561 | `strings` | `jsrun` | `main` | `"6:5:x, y, z"` | — | — | `strings.elm` |
| 562 | `subpartial` | `jsrun` | `main` | `2` | — | — | `subpartial.elm` |
| 563 | `strings` | `jsfallback` | `main` | `"6:5:x, y, z"` | — | — | `strings.elm` |
| 564 | `records` | `jsfallback` | `main` | `40` | — | — | `records.elm` |
| 565 | `listcase` | `jsfallback` | `main` | `15` | — | — | `listcase.elm` |
| 566 | `adtcase` | `jsfallback` | `main` | `13` | — | — | `adtcase.elm` |
| 567 | `arraybasic` | `jsfallback` | `main` | `20799` | — | — | `arraybasic.elm` |
| 568 | `taildeep` | `jsfallback` | `main` | `10000000` | — | — | `taildeep.elm` |
| 569 | `tailswap` | `jsfallback` | `main` | `21` | — | — | `tailswap.elm` |
| 570 | `wasm2int` | `jsfallback` | `main` | `42` | — | — | `wasm2int.elm` |
| 571 | `wasm2string` | `jsfallback` | `main` | `6` | — | — | `wasm2string.elm` |
| 572 | `wasm2import` | `jsfallback` | `main` | `true` | — | — | `wasm2import.elm` |
| 573 | `wasm2record` | `jsfallback` | `main` | `true` | — | — | `wasm2record.elm` |
| 574 | `wasm2cons` | `jsfallback` | `main` | `true` | — | — | `wasm2cons.elm` |
| 575 | `wasm2adt` | `jsfallback` | `main` | `true` | — | — | `wasm2adt.elm` |

---
Generated from `tests/elm-fixtures/run-elm-gate.sh`; 575 checks.
