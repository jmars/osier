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

**824 registered checks.** Run from the repo root, the gate prints
`PASS=824 FAIL=0` on the frozen artifact. `docs/research/osier-paper.md`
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
| 24 | `affinev` | `run` | `main` | `186` | — | — | `affinev.elm` |
| 25 | `affinev` | `run` | `direct` | `11` | `10` | — | `affinev.elm` |
| 26 | `affinev` | `run` | `binder` | `11` | `10` | — | `affinev.elm` |
| 27 | `affinev` | `run` | `shared` | `30` | `10` | — | `affinev.elm` |
| 28 | `affinev` | `run` | `captured` | `23` | `10` | — | `affinev.elm` |
| 29 | `affinev` | `run` | `nested` | `6` | `5` | — | `affinev.elm` |
| 30 | `affinev` | `run` | `wild` | `10` | `10` | — | `affinev.elm` |
| 31 | `affinev` | `run` | `esc` | `10` | `10` | — | `affinev.elm` |
| 32 | `affinev` | `run` | `twoAlt` | `12` | `10` | — | `affinev.elm` |
| 33 | `affinev` | `run` | `nobind` | `7` | `10` | — | `affinev.elm` |
| 34 | `affinev` | `run` | `pair` | `34` | `3 4` | — | `affinev.elm` |
| 35 | `affinev` | `run` | `litArg` | `17` | `10` | — | `affinev.elm` |
| 36 | `affinev` | `run` | `retRead` | `15` | `10` | — | `affinev.elm` |
| 37 | `affince` | `run` | `main` | `376` | — | — | `affince.elm` |
| 38 | `affince` | `run` | `relink` | `15` | — | — | `affince.elm` |
| 39 | `affince` | `run` | `maphead` | `36` | — | — | `affince.elm` |
| 40 | `affince` | `run` | `trunc` | `30` | — | — | `affince.elm` |
| 41 | `affince` | `run` | `shared` | `37` | — | — | `affince.elm` |
| 42 | `affince` | `run` | `callarg` | `10` | — | — | `affince.elm` |
| 43 | `affince` | `run` | `emptyArg` | `4` | — | — | `affince.elm` |
| 44 | `affince` | `run` | `consTail` | `10` | — | — | `affince.elm` |
| 45 | `affince` | `run` | `deep` | `231` | — | — | `affince.elm` |
| 46 | `lexselftail` | `run` | `main` | `500500` | — | — | `lexselftail.elm` |
| 47 | `applytwice` | `run` | `main` | `12` | — | — | `applytwice.elm` |
| 48 | `countdown` | `run` | `countdown` | `0` | `100000` | — | `countdown.elm` |
| 49 | `eqlist` | `run` | `main` | `true` | — | — | `eqlist.elm` |
| 50 | `const` | `run` | `answer` | `42` | — | — | `const.elm` |
| 51 | `partial` | `run` | `main` | `8` | — | — | `partial.elm` |
| 52 | `subpartial` | `run` | `main` | `2` | — | — | `subpartial.elm` |
| 53 | `overapply` | `run` | `main` | `10` | — | — | `overapply.elm` |
| 54 | `curry` | `run` | `main` | `3` | — | — | `curry.elm` |
| 55 | `opvalue` | `run` | `main` | `3` | — | — | `opvalue.elm` |
| 56 | `crossref` | `run` | `main` | `42` | — | — | `crossref.elm` |
| 57 | `selfqual` | `run` | `main` | `42` | — | — | `selfqual.elm` |
| 58 | `listcase` | `run` | `main` | `15` | — | — | `listcase.elm` |
| 59 | `adteval` | `run` | `main` | `20` | — | — | `adteval.elm` |
| 60 | `adtcase` | `run` | `main` | `13` | — | — | `adtcase.elm` |
| 61 | `letcase` | `run` | `main` | `4` | — | — | `letcase.elm` |
| 62 | `countcase` | `run` | `main` | `0` | — | — | `countcase.elm` |
| 63 | `symeq` | `run` | `main` | `1` | — | — | `symeq.elm` |
| 64 | `fdstream` | `run` | `main` | `1` | — | — | `fdstream.elm` |
| 65 | `patterns` | `run` | `main` | `1151` | — | — | `patterns.elm` |
| 66 | `boolcase` | `run` | `main` | `0` | — | — | `boolcase.elm` |
| 67 | `records` | `run` | `main` | `40` | — | — | `records.elm` |
| 68 | `shortcircuit` | `run` | `main` | `1` | — | — | `shortcircuit.elm` |
| 69 | `biglist` | `run` | `main` | `2003000` | — | — | `biglist.elm` |
| 70 | `strings` | `run` | `main` | `"6:5:x, y, z"` | — | — | `strings.elm` |
| 71 | `multimod` | `run2` | `main` | `42` | — | — | `multimod.elm` |
| 72 | `floatlit` | `run` | `main` | `2.0` | — | — | `floatlit.elm` |
| 73 | `floatarith` | `run` | `main` | `4.0` | — | — | `floatarith.elm` |
| 74 | `floatdiv` | `run` | `main` | `3.5` | — | — | `floatdiv.elm` |
| 75 | `floatmix` | `run` | `main` | `3.5` | — | — | `floatmix.elm` |
| 76 | `floatcmp` | `run` | `main` | `true` | — | — | `floatcmp.elm` |
| 77 | `floatfun` | `run` | `area` | `12.0` | `2.0` | — | `floatfun.elm` |
| 78 | `floatpartial` | `run` | `main` | `3.5` | — | — | `floatpartial.elm` |
| 79 | `floatineq` | `run` | `main` | `true` | — | — | `floatineq.elm` |
| 80 | `tofloatexp` | `intproc` | `e6022` | `0\|"6.022e+23"\|` | — | — | `tofloatexp.elm` |
| 81 | `tofloatexp` | `intproc` | `eneg7` | `0\|"1e-7"\|` | — | — | `tofloatexp.elm` |
| 82 | `tofloatexp` | `intproc` | `denormal` | `0\|"4.9406564584124655e-16"\|` | — | — | `tofloatexp.elm` |
| 83 | `tofloatexp` | `intproc` | `negfrac` | `0\|"-0.0025"\|` | — | — | `tofloatexp.elm` |
| 84 | `tofloatexp` | `intproc` | `plain` | `0\|"1.602177"\|` | — | — | `tofloatexp.elm` |
| 85 | `tofloatexp` | `intproc` | `bigexp` | `0\|"1e+22 1e+23"\|` | — | — | `tofloatexp.elm` |
| 86 | `tofloatexp` | `intproc` | `tinyexp` | `0\|"1e-22"\|` | — | — | `tofloatexp.elm` |
| 87 | `tofloatexp` | `intproc` | `bits` | `0\|"ok ok ok ok ok ok ok ok"\|` | — | — | `tofloatexp.elm` |
| 88 | `tofloatexp` | `intproc` | `rejects` | `0\|"Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing"\|` | — | — | `tofloatexp.elm` |
| 89 | `typelit` | `intproc` | `floatarg` | `0\|4.0\|` | — | — | `typelit.elm` |
| 90 | `typelit` | `intproc` | `intarg` | `0\|4\|` | — | — | `typelit.elm` |
| 91 | `typelit` | `intproc` | `flexlit` | `0\|3\|` | — | — | `typelit.elm` |
| 92 | `typelit` | `intproc` | `negfloat` | `0\|-3.0\|` | — | — | `typelit.elm` |
| 93 | `typelit` | `intproc` | `negint` | `0\|-3\|` | — | — | `typelit.elm` |
| 94 | `monolit` | `intproc` | `main` | `0\|6765\|` | — | — | `monolit.elm` |
| 95 | `mxint` | `run` | `main` | `175` | — | — | `mxint.elm` |
| 96 | `mxstring` | `run` | `main` | `"2:Ann, Bo\|Hi Ann!"` | — | — | `mxstring.elm` |
| 97 | `iofile` | `run_io` | `main` | `"echo:hello\n"` | — | `hello.txt` | `iofile.elm` |
| 98 | `iofile` | `out_cmp` | — | — | — | — | — |
| 99 | `ioecho` | `run_io` | `main` | `hello\nworld\n2` | — | `echo.txt` | `ioecho.elm` |
| 100 | `readfile` | `run` | `main` | `runtime: cannot open file for read-file-as-string\n"hello=[hello\n] missing=[] empty=[] big=70000/tail-ok"` | — | — | `readfile.elm` |
| 101 | `taskpure` | `run` | `main` | `42` | — | — | `taskpure.elm` |
| 102 | `taskseq` | `run` | `main` | `6` | — | — | `taskseq.elm` |
| 103 | `taskattempt` | `run` | `main` | `"boom"` | — | — | `taskattempt.elm` |
| 104 | `execpipe` | `run` | `main` | `"0\|ho\|"` | — | — | `execpipe.elm` |
| 105 | `execenv` | `run` | `main` | `"hello\|1\|/tmp"` | — | — | `execenv.elm` |
| 106 | `execglob` | `run` | `main` | `"tests/elm-fixtures/globdir/?\|.\ntests/elm-fixtures/globdir/*\|.,..,x.txt\ntests/elm-fixtures/globdir/.*\|.,..\nexecbig.txt,execchain.txt,execenv.txt,execfallback.out.txt,execfallback.txt,execglob.txt,exechost.txt,execmal.txt,execnofile.txt,execpipe.txt,execsubchain.txt"` | — | — | `execglob.elm` |
| 107 | `asyncorder` | `run` | `main` | `"file,ran"` | — | — | `asyncorder.elm` |
| 108 | `fastexec` | `run` | `main` | `"0\|hi\n\|"` | — | — | `fastexec.elm` |
| 109 | `exechost` | `runhost` | `main` | `"3\|88894\|12345678910\|oops"` | — | — | `exechost.elm` |
| 110 | `execfallback` | `runhost` | `main` | `"ok"` | — | — | `execfallback.elm` |
| 111 | `execfallback` | `out_cmp` | — | — | — | — | — |
| 112 | `execmal` | `run` | `main` | `qbe-rt: qbe-rt: halt (a Mid prim reached its halt arm)` | — | — | `execmal.elm` |
| 113 | `execchain` | `run` | `main` | `"0\|start\nor-ran\nend\n\|"` | — | — | `execchain.elm` |
| 114 | `execsubchain` | `run` | `main` | `"0\|a\nb\n\|"` | — | — | `execsubchain.elm` |
| 115 | `execbig` | `run` | `main` | `"0\|168894\|0"` | — | — | `execbig.elm` |
| 116 | `execnofile` | `run` | `main` | `"1\|\|Input redirect file not found: no-such-file.txt\n"` | — | — | `execnofile.elm` |
| 117 | `asyncpure` | `run` | `main` | `"abc"` | — | — | `asyncpure.elm` |
| 118 | `signaldeath` | `sigdeath` | `main` | `"137\|\|"` | — | — | `signaldeath.elm` |
| 119 | `signaldeathasync` | `sigdeath` | `main` | `"137\|\|"` | — | — | `signaldeathasync.elm` |
| 120 | `dup` | `compile_error` | — | `duplicate top-level definition in Dup: f` | — | — | `dup.elm` |
| 121 | `shadowerr` | `compile_error` | — | `is both a top-level definition and imported via` | — | — | `shadowerr.elm` |
| 122 | `shadowtyperr` | `compile_error` | — | `is both a top-level definition and imported via` | — | — | `shadowtyperr.elm` |
| 123 | `ambimperr` | `compile_error` | — | `from two different modules` | — | — | `ambimperr.elm` |
| 124 | `cmporder` | `run` | `main` | `"LT GT EQ LT EQ LT GT EQ LT EQ LT EQ GT LT EQ LT LT EQ"` | — | — | `cmporder.elm` |
| 125 | `resultmaybe` | `run` | `main` | `"42 7 12 N 1 0 7 N 123 O42 E 9 5 O42 E E4 77 N O8 E 1 0 O6"` | — | — | `resultmaybe.elm` |
| 126 | `dictbasic` | `run` | `main` | `-1956` | — | — | `dictbasic.elm` |
| 127 | `setops` | `run` | `main` | `168` | — | — | `setops.elm` |
| 128 | `dictstress` | `run` | `main` | `1533354` | — | — | `dictstress.elm` |
| 129 | `bitwise` | `run` | `main` | `446` | — | — | `bitwise.elm` |
| 130 | `arraybasic` | `run` | `main` | `20799` | — | — | `arraybasic.elm` |
| 131 | `arraystress` | `run` | `main` | `7947531` | — | — | `arraystress.elm` |
| 132 | `vecfill` | `run` | `fill` | `499999500000` | `1000000` | — | `vecfill.elm` |
| 133 | `strunit` | `run` | `main` | `"111111111111111111111111111111111111111111111111111\|42.5\|2.0\|  一"` | — | — | `strunit.elm` |
| 134 | `p2pad` | `run` | `main` | `"11111111111111\|========================================\|    ab\|ab    "` | — | — | `p2pad.elm` |
| 135 | `nowunit` | `run` | `main` | `"now-ok order-ok"` | — | — | `nowunit.elm` |
| 136 | `progio` | `run_hostio` | `main` | `echo:01234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789\n"01234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789\|set\|pid-ok\|/tmp"` | — | `progio.txt` | `progio.elm` |
| 137 | `progio` | `out_cmp` | — | — | — | — | — |
| 138 | `readpipe` | `run_pipe` | `main` | `"pipe=[hello] big=70000"` | — | — | `readpipe.elm` |
| 139 | `dirunit` | `run` | `main` | `"alpha.txt,beta.txt,gamma/"` | — | — | `dirunit.elm` |
| 140 | `statunit` | `run` | `main` | `"s12-ok nd-ok reg-ok treg-ok mtime-ok s8-ok dir-ok nfile-ok tdir-ok miss-ok"` | — | — | `statunit.elm` |
| 141 | `statplus` | `run` | `main` | `"statplus-ok"` | — | — | `statplus.elm` |
| 142 | `rowpoly` | `run` | `main` | `34` | — | — | `rowpoly.elm` |
| 143 | `extrec` | `run` | `main` | `29` | — | — | `extrec.elm` |
| 144 | `insrec` | `run` | `main` | `105` | — | — | `insrec.elm` |
| 145 | `remrec` | `run` | `main` | `8` | — | — | `remrec.elm` |
| 146 | `rmprobe` | `run` | `main` | `6` | — | — | `rmprobe.elm` |
| 147 | `scopedup` | `run` | `main` | `17` | — | — | `scopedup.elm` |
| 148 | `recalias` | `run` | `main` | `33` | — | — | `recalias.elm` |
| 149 | `appendres` | `run` | `main` | `5` | — | — | `appendres.elm` |
| 150 | `tyerr_update_missing_field` | `compile_error` | — | `does not have field` | — | — | `tyerr_update_missing_field.elm` |
| 151 | `tyerr_ambiguous_append` | `compile_error` | — | `ambiguous` | — | — | `tyerr_ambiguous_append.elm` |
| 152 | `tyerr_numstr` | `compile_error` | — | `unify number with String` | — | — | `tyerr_numstr.elm` |
| 153 | `tyerr_arity` | `compile_error` | — | `apply non-function` | — | — | `tyerr_arity.elm` |
| 154 | `tyerr_remove_absent` | `compile_error` | — | `does not have field` | — | — | `tyerr_remove_absent.elm` |
| 155 | `rowgadt_select` | `compile_clean` | — | — | — | — | `rowgadt_select.elm` |
| 156 | `rowgadt_setx` | `compile_clean` | — | — | — | — | `rowgadt_setx.elm` |
| 157 | `rowgadt_absentfield` | `compile_error` | — | `is rigid` | — | — | `rowgadt_absentfield.elm` |
| 158 | `rowgadt_escape` | `compile_error` | — | `record does not have field l` | — | — | `rowgadt_escape.elm` |
| 159 | `rowgadt_eval` | `run` | `main` | `[cons 1 . true]` | — | — | `rowgadt_eval.elm` |
| 160 | `rowgadt_evalbad` | `compile_error` | — | `escaping row equation` | — | — | `rowgadt_evalbad.elm` |
| 161 | `rowgadt_het` | `run` | `main` | `"hi3"` | — | — | `rowgadt_het.elm` |
| 162 | `rowgadt_noescape` | `compile_error` | — | `is rigid` | — | — | `rowgadt_noescape.elm` |
| 163 | `rowgadt_l3i` | `run` | `main` | `"3"` | — | — | `rowgadt_l3i.elm` |
| 164 | `rowgadt_l3ii` | `compile_error` | — | `cannot unify {k:a\| b} with {\| a}` | — | — | `rowgadt_l3ii.elm` |
| 165 | `rowgadt_l3iii` | `run` | `main` | `1` | — | — | `rowgadt_l3iii.elm` |
| 166 | `rowgadt_hget` | `compile_clean` | — | — | — | — | `rowgadt_hget.elm` |
| 167 | `rowgadt_hget_bare` | `compile_clean` | — | — | — | — | `rowgadt_hget_bare.elm` |
| 168 | `rowgadt_hget_escape` | `compile_error` | — | `escaping row equation` | — | — | `rowgadt_hget_escape.elm` |
| 169 | `rowgadt_hget_badhead` | `compile_error` | — | `is rigid` | — | — | `rowgadt_hget_badhead.elm` |
| 170 | `rowgadt_escape_launder` | `compile_error` | — | `escaping row equation` | — | — | `rowgadt_escape_launder.elm` |
| 171 | `rowgadt_escape_wildcard` | `compile_error` | — | `escaping row equation` | — | — | `rowgadt_escape_wildcard.elm` |
| 172 | `rowgadt_ce1_prealias` | `compile_error` | — | `escaping row equation` | — | — | `rowgadt_ce1_prealias.elm` |
| 173 | `rowgadt_shape_rebuild` | `compile_clean` | — | — | — | — | `rowgadt_shape_rebuild.elm` |
| 174 | `rowgadt_dup_rebuild` | `compile_clean` | — | — | — | — | `rowgadt_dup_rebuild.elm` |
| 175 | `rowgadt_dup_fewer` | `compile_error` | — | `cannot unify a with {x:Int\|` | — | — | `rowgadt_dup_fewer.elm` |
| 176 | `rowgadt_fsm` | `run` | `main` | `"open:42"` | — | — | `rowgadt_fsm.elm` |
| 177 | `rowgadt_fsm_bad` | `compile_error` | — | `missing field closed` | — | — | `rowgadt_fsm_bad.elm` |
| 178 | `rowgadt_fsm_narrow` | `compile_error` | — | `cannot be unified with {broken:a\| b}` | — | — | `rowgadt_fsm_narrow.elm` |
| 179 | `rowgadt_fsm_nested` | `run` | `main` | `"open:42"` | — | — | `rowgadt_fsm_nested.elm` |
| 180 | `rowgadt_fsm_nested_bad` | `compile_error` | — | `cannot be unified with {broken:a\| b}` | — | — | `rowgadt_fsm_nested_bad.elm` |
| 181 | `aliasrow_readl` | `compile_error` | — | `is rigid (from the signature) and cannot be unified with {l:a\| b}` | — | — | `aliasrow_readl.elm` |
| 182 | `aliasrow_tailread` | `compile_error` | — | `is rigid (from the signature) and cannot be unified with {l:a\| b}` | — | — | `aliasrow_tailread.elm` |
| 183 | `aliasrow_boguswitness` | `compile_error` | — | `cannot determine label a from a row with no fields` | — | — | `aliasrow_boguswitness.elm` |
| 184 | `aliasrow_twocalls` | `compile_error` | — | `missing field l` | — | — | `aliasrow_twocalls.elm` |
| 185 | `aliasrow_plainread` | `compile_error` | — | `annotation is too general` | — | — | `aliasrow_plainread.elm` |
| 186 | `aliasrow_known` | `run` | `main` | `"7"` | — | — | `aliasrow_known.elm` |
| 187 | `aliasrow_fsm` | `run` | `main` | `"open:42\|open:42"` | — | — | `aliasrow_fsm.elm` |
| 188 | `aliasrow_witnessok` | `run` | `main` | `"1"` | — | — | `aliasrow_witnessok.elm` |
| 189 | `aliasrow_twook` | `run` | `main` | `"4"` | — | — | `aliasrow_twook.elm` |
| 190 | `aliasrow_inline_twin` | `compile_error` | — | `missing field l` | — | — | `aliasrow_inline_twin.elm` |
| 191 | `aliasrow_xmodule` | `compile_error2` | — | `cannot unify a with {\| a}` | — | — | `aliasrow_xmodule.elm` |
| 192 | `alias_poly_field_disconnect` | `compile_error` | — | `annotation is too general: the definition specializes a type variable the annotation promises to keep general` | — | — | `alias_poly_field_disconnect.elm` |
| 193 | `alias_swap_hang` | `run` | `main` | `"1s"` | — | — | `alias_swap_hang.elm` |
| 194 | `alias_inout_hang` | `run` | `main` | `"3"` | — | — | `alias_inout_hang.elm` |
| 195 | `alias_hk2_hang` | `run` | `main` | `"3"` | — | — | `alias_hk2_hang.elm` |
| 196 | `alias_row2` | `compile_error` | — | `cannot unify a with {\| a}` | — | — | `alias_row2.elm` |
| 197 | `rowgadt_lvar` | `run` | `main` | `"(1 + x)"` | — | — | `rowgadt_lvar.elm` |
| 198 | `rowgadt_lvar_refuse` | `compile_error` | — | `is rigid` | — | — | `rowgadt_lvar_refuse.elm` |
| 199 | `labelget` | `run` | `main` | `"7:hi"` | — | — | `labelget.elm` |
| 200 | `labelname` | `stagehook` | `main` | `"x"` | `LabelGen.emit labelgen_gen` | — | `labelname.elm` |
| 201 | `labelnarrow` | `run` | `main` | `"7:42"` | — | — | `labelnarrow.elm` |
| 202 | `labelrefuse` | `compile_error` | — | `is a label variable here` | — | — | `labelrefuse.elm` |
| 203 | `labeluser_type` | `run` | `main` | `"5"` | — | — | `labeluser_type.elm` |
| 204 | `labeluser_ctor` | `run` | `main` | `"x:y"` | — | — | `labeluser_ctor.elm` |
| 205 | `adtgaps` | `compile_error` | — | `non-exhaustive case` | — | — | `adtgaps.elm` |
| 206 | `refutneg` | `compile_error` | — | `non-exhaustive case` | — | — | `refutneg.elm` |
| 207 | `refutpos` | `run` | `main` | `5` | — | — | `refutpos.elm` |
| 208 | `refutbare` | `compile_error` | — | `non-exhaustive case` | — | — | `refutbare.elm` |
| 209 | `rowgadt_ce2_barevar` | `compile_error` | — | `cannot unify Int with String` | — | — | `rowgadt_ce2_barevar.elm` |
| 210 | `rowgadt_ce2_plain` | `compile_error` | — | `cannot unify RowgadtCe2Plain.Expr with String` | — | — | `rowgadt_ce2_plain.elm` |
| 211 | `rowgadt_ce3_fieldalias` | `compile_error` | — | `type variable a is rigid` | — | — | `rowgadt_ce3_fieldalias.elm` |
| 212 | `rowgadt_ce3a_tuple` | `compile_error` | — | `infinite type` | — | — | `rowgadt_ce3a_tuple.elm` |
| 213 | `rowgadt_ce3b_prealias` | `compile_error` | — | `infinite type` | — | — | `rowgadt_ce3b_prealias.elm` |
| 214 | `rowgadt_ce3c_let` | `compile_error` | — | `infinite type` | — | — | `rowgadt_ce3c_let.elm` |
| 215 | `liftself` | `run` | `main` | `515` | — | — | `liftself.elm` |
| 216 | `liftmutual` | `run` | `main` | `42` | — | — | `liftmutual.elm` |
| 217 | `liftfirstclass` | `run` | `main` | `100` | — | — | `liftfirstclass.elm` |
| 218 | `liftshadow` | `run` | `main` | `13` | — | — | `liftshadow.elm` |
| 219 | `liftfwd` | `run` | `main` | `6` | — | — | `liftfwd.elm` |
| 220 | `liftfwdmix` | `run` | `main` | `11` | — | — | `liftfwdmix.elm` |
| 221 | `liftnested` | `run` | `main` | `1002` | — | — | `liftnested.elm` |
| 222 | `liftnestedtuple` | `run` | `main` | `1003` | — | — | `liftnestedtuple.elm` |
| 223 | `liftnestedfinal` | `run` | `main` | `1002` | — | — | `liftnestedfinal.elm` |
| 224 | `liftnestedrec` | `run` | `main` | `100` | — | — | `liftnestedrec.elm` |
| 225 | `liftdelegate` | `run` | `main` | `5` | — | — | `liftdelegate.elm` |
| 226 | `liftdelegmut` | `run` | `main` | `0` | — | — | `liftdelegmut.elm` |
| 227 | `liftprelude` | `run` | `main` | `7` | — | — | `liftprelude.elm` |
| 228 | `liftenclosing` | `run` | `main` | `100` | — | — | `liftenclosing.elm` |
| 229 | `liftseqcap` | `run` | `main` | `2` | — | — | `liftseqcap.elm` |
| 230 | `liftfwdback` | `run` | `main` | `6` | — | — | `liftfwdback.elm` |
| 231 | `liftcapconfl` | `run` | `main` | `51` | — | — | `liftcapconfl.elm` |
| 232 | `liftcapconfl2` | `run` | `main` | `51` | — | — | `liftcapconfl2.elm` |
| 233 | `liftmodfwd` | `run` | `main` | `999` | — | — | `liftmodfwd.elm` |
| 234 | `liftpreludefwd` | `run` | `main` | `2` | — | — | `liftpreludefwd.elm` |
| 235 | `liftprelfwdfn` | `run` | `main` | `1000` | — | — | `liftprelfwdfn.elm` |
| 236 | `liftstaycall` | `run` | `main` | `702` | — | — | `liftstaycall.elm` |
| 237 | `liftdisjoint` | `run` | `main` | `35` | — | — | `liftdisjoint.elm` |
| 238 | `liftvaluecycle` | `compile_error` | — | `unknown name: v` | — | — | `liftvaluecycle.elm` |
| 239 | `liftrefuse` | `compile_error` | — | `unknown name: a` | — | — | `liftrefuse.elm` |
| 240 | `liftstayfwd` | `run` | `main` | `999` | — | — | `liftstayfwd.elm` |
| 241 | `liftcycshadows` | `run` | `main` | `0` | — | — | `liftcycshadows.elm` |
| 242 | `liftrelaxleak` | `run` | `main` | `999` | — | — | `liftrelaxleak.elm` |
| 243 | `liftdisjointshadow` | `run` | `main` | `3` | — | — | `liftdisjointshadow.elm` |
| 244 | `natcalloverflow` | `natdepth` | `main` | `500500` | `1000 20000 100000` | — | `natcalloverflow.elm` |
| 245 | `intcorner` | `intproc` | `wrapmul` | `0\|0\|` | `1` | — | `intcorner.elm` |
| 246 | `intcorner` | `intproc` | `truncdiv` | `0\|-3\|` | `7` | — | `intcorner.elm` |
| 247 | `intcorner` | `intproc` | `divzero` | `1\|\|qbe-rt: division by zero: `// 0` has no i64 value` | `0` | — | `intcorner.elm` |
| 248 | `intcorner` | `intproc` | `minbyneg` | `1\|\|qbe-rt: division overflow: `INT64_MIN // -1` is 2^63, which is not an i64` | `1` | — | `intcorner.elm` |
| 249 | `intbig` | `intproc` | `maxi64` | `0\|9223372036854775807\|` | — | — | `intbig.elm` |
| 250 | `intbig` | `intproc` | `mini64` | `0\|-9223372036854775808\|` | — | — | `intbig.elm` |
| 251 | `intbig` | `intproc` | `above53` | `0\|9007199254740993\|` | — | — | `intbig.elm` |
| 252 | `intbig` | `intproc` | `bigmul` | `0\|1152921504606846975\|` | — | — | `intbig.elm` |
| 253 | `intbig` | `intproc` | `bigdiff` | `0\|1152921504606846976\|` | — | — | `intbig.elm` |
| 254 | `intbig` | `intproc` | `hexmax` | `0\|9223372036854775807\|` | — | — | `intbig.elm` |
| 255 | `intbig` | `intproc` | `patmatch` | `0\|1\|` | `9223372036854775807` | — | `intbig.elm` |
| 256 | `intbig` | `intproc` | `patmatch` | `0\|0\|` | `5` | — | `intbig.elm` |
| 257 | `inttoobigparse` | `intreject` | — | `parse error at row 16 column 5: integer literal `99999999999999999999` is out of range: this language's Int is a signed 64-bit integer` | — | — | `inttoobigparse.elm` |
| 258 | `inttoobig` | `intreject` | — | `integer literal `9223372036854775808` is out of range: it is the magnitude of INT64_MIN` | — | — | `inttoobig.elm` |
| 259 | `inttoobighex` | `intreject` | — | `integer literal `9223372036854775808` is out of range: it is the magnitude of INT64_MIN` | — | — | `inttoobighex.elm` |
| 260 | `boxfloat` | `intproc` | `boxadd` | `0\|1152921504606847000.0\|` | — | — | `boxfloat.elm` |
| 261 | `boxfloat` | `intproc` | `boxaddrev` | `0\|1152921504606847000.0\|` | — | — | `boxfloat.elm` |
| 262 | `boxfloat` | `intproc` | `boxbigsum` | `0\|11152921504606847000.0\|` | — | — | `boxfloat.elm` |
| 263 | `boxfloat` | `intproc` | `boxaddint` | `0\|2305843009213693953\|` | — | — | `boxfloat.elm` |
| 264 | `boxfloat` | `intproc` | `boxnegint` | `0\|-2305843009213693952\|` | — | — | `boxfloat.elm` |
| 265 | `boxfloat` | `intproc` | `boxnegbox` | `0\|-2305843009213693954\|` | — | — | `boxfloat.elm` |
| 266 | `cmpfast` | `intproc` | `ltfix` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 267 | `cmpfast` | `intproc` | `lefix` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 268 | `cmpfast` | `intproc` | `gtfix` | `0\|0\|` | `1` | — | `cmpfast.elm` |
| 269 | `cmpfast` | `intproc` | `gefix` | `0\|0\|` | `1` | — | `cmpfast.elm` |
| 270 | `cmpfast` | `intproc` | `boolgt` | `0\|false\|` | `1` | — | `cmpfast.elm` |
| 271 | `cmpfast` | `intproc` | `ltfloat` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 272 | `cmpfast` | `intproc` | `boxedlt` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 273 | `cmpfast` | `intproc` | `boxfix` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 274 | `cmpfast` | `intproc` | `nanlt` | `0\|0\|` | `1` | — | `cmpfast.elm` |
| 275 | `cmpfast` | `intproc` | `nanle` | `0\|0\|` | `1` | — | `cmpfast.elm` |
| 276 | `cmpfast` | `intproc` | `inflt` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 277 | `cmpfast` | `intproc` | `infge` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 278 | `s4w` | `intproc` | `main` | `0\|11111110110101\|` | `3` | — | `s4w.elm` |
| 279 | `s4w` | `intproc` | `bigLt` | `0\|true\|` | `1152921504606846976` | — | `s4w.elm` |
| 280 | `s4w` | `intproc` | `bigEq` | `0\|true\|` | `1152921504606846976` | — | `s4w.elm` |
| 281 | `s4w` | `intproc` | `bigEq2` | `0\|true\|` | `1152921504606846976 1152921504606846976` | — | `s4w.elm` |
| 282 | `s4w` | `intproc` | `bigGe` | `0\|true\|` | `1152921504606846976` | — | `s4w.elm` |
| 283 | `s4w` | `intproc` | `negBig` | `0\|true\|` | `-1152921504606846977` | — | `s4w.elm` |
| 284 | `s4w` | `intproc` | `wrapCmp` | `0\|false\|` | `9223372036854775807` | — | `s4w.elm` |
| 285 | `s4w` | `intproc` | `regDiv` | `0\|-3\|` | `0` | — | `s4w.elm` |
| 286 | `s4w` | `intproc` | `regMod` | `0\|1\|` | `0` | — | `s4w.elm` |
| 287 | `s4w` | `intproc` | `regNegDiv` | `0\|-3\|` | `0` | — | `s4w.elm` |
| 288 | `s4w` | `intproc` | `addp` | `0\|8\|` | `3 5` | — | `s4w.elm` |
| 289 | `s4w` | `intproc` | `addp` | `0\|-1\|` | `-4 3` | — | `s4w.elm` |
| 290 | `s4w` | `intproc` | `subp` | `0\|-2\|` | `3 5` | — | `s4w.elm` |
| 291 | `s4w` | `intproc` | `subp` | `0\|-1\|` | `-4 -3` | — | `s4w.elm` |
| 292 | `s4w` | `intproc` | `mulp` | `0\|42\|` | `6 7` | — | `s4w.elm` |
| 293 | `s4w` | `intproc` | `mulp` | `0\|-12\|` | `-3 4` | — | `s4w.elm` |
| 294 | `s4w` | `intproc` | `chain3` | `0\|6\|` | `1 2 3` | — | `s4w.elm` |
| 295 | `s4w` | `intproc` | `mixed` | `0\|15\|` | `2 3 4 1` | — | `s4w.elm` |
| 296 | `s4w` | `intproc` | `letTwice` | `0\|14\|` | `3 4` | — | `s4w.elm` |
| 297 | `s4w` | `intproc` | `letCall` | `0\|21\|` | `3 4` | — | `s4w.elm` |
| 298 | `s4w` | `intproc` | `letList` | `0\|14\|` | `3 4` | — | `s4w.elm` |
| 299 | `s4w` | `intproc` | `letCapture` | `0\|7\|` | `3 4` | — | `s4w.elm` |
| 300 | `s4w` | `intproc` | `letCase` | `0\|10\|` | `1 0` | — | `s4w.elm` |
| 301 | `s4w` | `intproc` | `letCase` | `0\|20\|` | `2 0` | — | `s4w.elm` |
| 302 | `s4w` | `intproc` | `appArm` | `0\|14\|` | `3 4` | — | `s4w.elm` |
| 303 | `s4w` | `intproc` | `appCtl` | `0\|7\|` | `3 4` | — | `s4w.elm` |
| 304 | `s4w` | `intproc` | `ovAdd` | `0\|1152921504606846976\|` | `1152921504606846975` | — | `s4w.elm` |
| 305 | `s4w` | `intproc` | `ovMul` | `0\|4611686018427387900\|` | `1152921504606846975` | — | `s4w.elm` |
| 306 | `s4w` | `intproc` | `ovSub` | `0\|-1152921504606846977\|` | `-1152921504606846976` | — | `s4w.elm` |
| 307 | `s4w` | `intproc` | `ovMax` | `0\|-9223372036854775808\|` | `9223372036854775807` | — | `s4w.elm` |
| 308 | `s4w` | `intproc` | `ovCell` | `0\|1152921504606846975\|` | `1152921504606846976` | — | `s4w.elm` |
| 309 | `s4w` | `intproc` | `ovRound` | `0\|1152921504606846975\|` | `1152921504606846975` | — | `s4w.elm` |
| 310 | `s4w` | `intproc` | `wrapAddCmp` | `0\|true\|` | `9223372036854775807` | — | `s4w.elm` |
| 311 | `intpow` | `intproc` | `powsmall` | `0\|1024\|` | — | — | `intpow.elm` |
| 312 | `intpow` | `intproc` | `powzero` | `0\|1\|` | — | — | `intpow.elm` |
| 313 | `intpow` | `intproc` | `powwrap` | `0\|0\|` | — | — | `intpow.elm` |
| 314 | `intpow` | `intproc` | `powbig` | `0\|4052555153018976267\|` | — | — | `intpow.elm` |
| 315 | `intpow` | `intproc` | `powneg` | `1\|\|qbe-rt: negative exponent: `^` requires an exponent >= 0` | `1` | — | `intpow.elm` |
| 316 | `floatkernel` | `intproc` | `sqrtt` | `0\|1.5\|` | — | — | `floatkernel.elm` |
| 317 | `floatkernel` | `intproc` | `sqrttwo` | `0\|1.4142135623730951\|` | — | — | `floatkernel.elm` |
| 318 | `floatkernel` | `intproc` | `logbasetwo` | `0\|10.0\|` | — | — | `floatkernel.elm` |
| 319 | `floatkernel` | `intproc` | `logbasten` | `0\|2.9999999999999996\|` | — | — | `floatkernel.elm` |
| 320 | `floatkernel` | `intproc` | `logbasee` | `0\|1.6094379124341003\|` | — | — | `floatkernel.elm` |
| 321 | `floatkernel` | `intproc` | `sint` | `0\|0.8414709848078965\|` | — | — | `floatkernel.elm` |
| 322 | `floatkernel` | `intproc` | `cost` | `0\|0.5403023058681398\|` | — | — | `floatkernel.elm` |
| 323 | `floatkernel` | `intproc` | `tant` | `0\|1.5574077246549023\|` | — | — | `floatkernel.elm` |
| 324 | `floatkernel` | `intproc` | `asint` | `0\|0.5235987755982989\|` | — | — | `floatkernel.elm` |
| 325 | `floatkernel` | `intproc` | `acost` | `0\|1.0471975511965979\|` | — | — | `floatkernel.elm` |
| 326 | `floatkernel` | `intproc` | `atant` | `0\|0.7853981633974483\|` | — | — | `floatkernel.elm` |
| 327 | `floatkernel` | `intproc` | `atan2t` | `0\|0.4636476090008061\|` | — | — | `floatkernel.elm` |
| 328 | `floatkernel` | `intproc` | `et` | `0\|2.718281828459045\|` | — | — | `floatkernel.elm` |
| 329 | `floatkernel` | `intproc` | `pit` | `0\|3.141592653589793\|` | — | — | `floatkernel.elm` |
| 330 | `floatkernel` | `intproc` | `degreet` | `0\|3.141592653589793\|` | — | — | `floatkernel.elm` |
| 331 | `floatkernel` | `intproc` | `degreet60` | `0\|1.0471975511965976\|` | — | — | `floatkernel.elm` |
| 332 | `floatkernel` | `intproc` | `radianst` | `0\|1.0\|` | — | — | `floatkernel.elm` |
| 333 | `floatkernel` | `intproc` | `turnst` | `0\|3.141592653589793\|` | — | — | `floatkernel.elm` |
| 334 | `floatkernel` | `intproc` | `roundt` | `0\|3\|` | — | — | `floatkernel.elm` |
| 335 | `floatkernel` | `intproc` | `roundneg` | `0\|-2\|` | — | — | `floatkernel.elm` |
| 336 | `floatkernel` | `intproc` | `roundez` | `0\|0\|` | — | — | `floatkernel.elm` |
| 337 | `floatkernel` | `intproc` | `roundhalf` | `0\|0\|` | — | — | `floatkernel.elm` |
| 338 | `floatkernel` | `intproc` | `floort` | `0\|2\|` | — | — | `floatkernel.elm` |
| 339 | `floatkernel` | `intproc` | `floorneg` | `0\|-3\|` | — | — | `floatkernel.elm` |
| 340 | `floatkernel` | `intproc` | `ceilt` | `0\|3\|` | — | — | `floatkernel.elm` |
| 341 | `floatkernel` | `intproc` | `ceilneg` | `0\|-2\|` | — | — | `floatkernel.elm` |
| 342 | `floatkernel` | `intproc` | `trunct` | `0\|2\|` | — | — | `floatkernel.elm` |
| 343 | `floatkernel` | `intproc` | `truncneg` | `0\|-2\|` | — | — | `floatkernel.elm` |
| 344 | `floatkernel` | `intproc` | `isnansq` | `0\|1\|` | — | — | `floatkernel.elm` |
| 345 | `floatkernel` | `intproc` | `isnanplain` | `0\|0\|` | — | — | `floatkernel.elm` |
| 346 | `floatkernel` | `intproc` | `isnannull` | `0\|1\|` | — | — | `floatkernel.elm` |
| 347 | `floatkernel` | `intproc` | `isinft` | `0\|1\|` | — | — | `floatkernel.elm` |
| 348 | `floatkernel` | `intproc` | `isinfplain` | `0\|0\|` | — | — | `floatkernel.elm` |
| 349 | `floatkernel` | `intproc` | `roundnan` | `1\|\|qbe-rt: round: NaN or Infinity has no Int value` | — | — | `floatkernel.elm` |
| 350 | `floatkernel` | `intproc` | `floorinf` | `1\|\|qbe-rt: floor: NaN or Infinity has no Int value` | — | — | `floatkernel.elm` |
| 351 | `floatkernel` | `intproc` | `ceilinf` | `1\|\|qbe-rt: ceiling: NaN or Infinity has no Int value` | — | — | `floatkernel.elm` |
| 352 | `floatkernel` | `intproc` | `truncinf` | `1\|\|qbe-rt: truncate: NaN or Infinity has no Int value` | — | — | `floatkernel.elm` |
| 353 | `letstar` | `letrow` | `main` | `42` | — | — | `letstar.elm` |
| 354 | `letstar` | `letrow` | `andplus` | `42` | — | — | `letstar.elm` |
| 355 | `letstar` | `letrow` | `shortcircuit` | `-1` | — | — | `letstar.elm` |
| 356 | `letstar_res` | `letrow` | `main` | `42` | — | — | `letstar_res.elm` |
| 357 | `letstar_res` | `letrow` | `andplus` | `42` | — | — | `letstar_res.elm` |
| 358 | `letstar_res` | `letrow` | `shortcircuit` | `-1` | — | — | `letstar_res.elm` |
| 359 | `letstar_nobind` | `intreject` | — | `type error at 11:5: unknown name: andThen` | — | — | `letstar_nobind.elm` |
| 360 | `letstar_mixed` | `intreject` | — | `cannot unify Prelude.Maybe number with Prelude.Result` | — | — | `letstar_mixed.elm` |
| 361 | `letstar_ambig` | `intreject` | — | `is imported via `exposing` from two different modules: Maybe and Result` | — | — | `letstar_ambig.elm` |
| 362 | `letstar_three` | `intreject` | — | ``let+` takes exactly two bindings` | — | — | `letstar_three.elm` |
| 363 | `stageemit` | `stagerow` | `main` | `"hello, world!"` | — | — | `stageemit.elm` |
| 364 | `stagegen` | `stagerow` | `main` | `"module StageEmit exposing (main)\n\nmain : String\nmain = "hello, world!"\n"` | — | — | `stagegen.elm` |
| 365 | `stagewords` | `stagerow` | `main` | `"dot.sep 2 and bob"` | — | — | `stagewords.elm` |
| 366 | `stagewords` | `stagerow` | `blank` | `""` | — | — | `stagewords.elm` |
| 367 | `stageemit` | `stagesame` | — | `stagegen.module` | — | — | `stageemit.elm` |
| 368 | `stagenoq` | `intreject` | — | `a splice `.~e.` is only valid inside a quote` | — | — | `stagenoq.elm` |
| 369 | `stageopen` | `intreject` | — | `unterminated quote: the template must be closed with `>.`` | — | — | `stageopen.elm` |
| 370 | `stagensp` | `stagereject` | — | `cannot unify number with Staging.Code` | — | — | `stagensp.elm` |
| 371 | `stagenostr` | `stagereject` | — | `cannot unify Staging.Code with String` | — | — | `stagenostr.elm` |
| 372 | `stageconcat` | `stagereject` | — | `cannot unify appendable with Staging.Code` | — | — | `stageconcat.elm` |
| 373 | `typedquote_clean` | `stagerow` | `main` | `"40 + 2"` | — | — | `typedquote_clean.elm` |
| 374 | `typedquote_mini` | `stagerow` | `main` | `"(n) + ((n) + (n))"` | — | — | `typedquote_mini.elm` |
| 375 | `typedquote_residual` | `stagerow` | `main` | `"(1) + ((2) + (3))"` | — | — | `typedquote_residual.elm` |
| 376 | `typedquote_escape` | `stagereject` | — | `CodeResult tier_R` | — | — | `typedquote_escape.elm` |
| 377 | `typedquote_badbody` | `stagereject` | — | `cannot unify number with String` | — | — | `typedquote_badbody.elm` |
| 378 | `typedquote_badsplice` | `stagereject` | — | `cannot unify number with Code` | — | — | `typedquote_badsplice.elm` |
| 379 | `typedquote_notstring` | `stagereject` | — | `cannot unify Code {} Int with String` | — | — | `typedquote_notstring.elm` |
| 380 | `typedquote_binder_unchecked` | `stagereject` | — | `cannot unify a -> number with Int` | — | — | `typedquote_binder_unchecked.elm` |
| 381 | `typedquote_openrender` | `stagereject` | — | `open code cannot be rendered: bind x first` | — | — | `typedquote_openrender.elm` |
| 382 | `typedquote_labelref_rigid` | `stagereject` | — | `a label reference needs its label in the code` | — | — | `typedquote_labelref_rigid.elm` |
| 383 | `typedquote_binder_wronglabel` | `stagereject` | — | `a label binder must name a label the code` | — | — | `typedquote_binder_wronglabel.elm` |
| 384 | `typedquote_binder_dup` | `stagereject` | — | `a label binder must name a label the code` | — | — | `typedquote_binder_dup.elm` |
| 385 | `typedquote_binder_open` | `stagereject` | — | `open code cannot be rendered: bind y first` | — | — | `typedquote_binder_open.elm` |
| 386 | `typedquote_binder_escape` | `stagereject` | — | `escaping row equation` | — | — | `typedquote_binder_escape.elm` |
| 387 | `typedquote_binder_branch` | `stagereject` | — | `escaping row equation` | — | — | `typedquote_binder_branch.elm` |
| 388 | `typedquote_binder_badname` | `stagereject` | — | `a label binder` | — | — | `typedquote_binder_badname.elm` |
| 389 | `typedquote_binder_ok` | `stagerow` | `main` | `"(\\x -> x + 1)"` | — | — | `typedquote_binder_ok.elm` |
| 390 | `typedquote_ref_merge` | `stagerow` | `main` | `"(\\x -> (\\y -> x + y))"` | — | — | `typedquote_ref_merge.elm` |
| 391 | `typedquote_binder_alias` | `stagerow` | `main` | `"(\\q -> q)"` | — | — | `typedquote_binder_alias.elm` |
| 392 | `flexlit_quote` | `stagerow` | `main` | `"1"` | — | — | `flexlit_quote.elm` |
| 393 | `flexlit_flagship` | `stagerow` | `main` | `"1"` | — | — | `flexlit_flagship.elm` |
| 394 | `flexlit_int` | `flexlit_int` | `main` | `1` | — | — | `flexlit_int.elm` |
| 395 | `flexlit_float` | `flexlit_float` | `main` | `1.5` | — | — | `flexlit_float.elm` |
| 396 | `flexlit_string` | `elmerr` | — | `cannot unify number with a` | — | — | `flexlit_string.elm` |
| 397 | `flexlit_boolnum` | `elmerr` | — | `cannot unify number with a` | — | — | `flexlit_boolnum.elm` |
| 398 | `d3row` | `d3row` | `main` | `15` | — | — | `d3row.elm` |
| 399 | `labelenvget` | `labelenvget` | `main` | `"52"` | — | — | `labelenvget.elm` |
| 400 | `labelenv_noeq` | `intreject` | — | `is rigid (from the signature) and cannot be unified with {a:b\| c}` | — | — | `labelenv_noeq.elm` |
| 401 | `labelenv_absorb` | `intreject` | — | `cannot be unified with {a:Int\| b}` | — | — | `labelenv_absorb.elm` |
| 402 | `labelenv_leak` | `intreject` | — | `cannot be unified with {a:Int\| b}` | — | — | `labelenv_leak.elm` |
| 403 | `labelenv_wildcard` | `intreject` | — | `cannot be unified with {a:Int\| b}` | — | — | `labelenv_wildcard.elm` |
| 404 | `labelenv_twolabels` | `intreject` | — | `cannot be unified with {a:Int\| b}` | — | — | `labelenv_twolabels.elm` |
| 405 | `labelenv_krow` | `intreject` | — | `cannot be unified with {y:Int\| a}` | — | — | `labelenv_krow.elm` |
| 406 | `labelenv_quote` | `stagereject` | — | `CodeResult tier_R` | — | — | `labelenv_quote.elm` |
| 407 | `rank2_id` | `rank2_id` | `main` | `"1\|x"` | — | — | `rank2_id.elm` |
| 408 | `rank2_spec` | `rank2_spec` | `main` | `"1\|x"` | — | — | `rank2_spec.elm` |
| 409 | `rank2_nested` | `rank2_nested` | `main` | `2` | — | — | `rank2_nested.elm` |
| 410 | `rank2_rigid_neg` | `elmerr` | — | `cannot unify number with a` | — | — | `rank2_rigid_neg.elm` |
| 411 | `rank2_branch_neg` | `elmerr` | — | `is rigid (from the signature) and cannot be unified with {x:a\| b}` | — | — | `rank2_branch_neg.elm` |
| 412 | `rank2_escape_neg` | `elmerr` | — | `the polymorphic argument's type variable escapes its argument` | — | — | `rank2_escape_neg.elm` |
| 413 | `rank2_posrefuse` | `rank2_posrefuse` | `main` | `"2\|x"` | — | — | `rank2_posrefuse.elm` |
| 414 | `rank2_shadow` | `elmerr` | — | `a nested `type` binder may not reuse a name that is used elsewhere in the same annotation (no shadowing)` | — | — | `rank2_shadow.elm` |
| 415 | `rank2_alpha` | `rank2_alpha` | `main` | `1` | — | — | `rank2_alpha.elm` |
| 416 | `rank2_aliasfield` | `rank2_aliasfield` | `main` | `41` | — | — | `rank2_aliasfield.elm` |
| 417 | `a2b_tuplepos` | `elmerr` | — | `a `type` binder is allowed only in a function's argument or result position, a record field, or a let annotation` | — | — | `a2b_tuplepos.elm` |
| 418 | `a2b_ctorarg` | `elmerr` | — | `a `type` binder is allowed only in a function's argument or result position, a record field, or a let annotation` | — | — | `a2b_ctorarg.elm` |
| 419 | `a2b_ctorresult` | `elmerr` | — | `a `type` binder is allowed only in a function's argument or result position, a record field, or a let annotation` | — | — | `a2b_ctorresult.elm` |
| 420 | `a2b_aliastop` | `elmerr` | — | `a `type` binder is allowed only in a function's argument or result position, a record field, or a let annotation` | — | — | `a2b_aliastop.elm` |
| 421 | `a2b_letsig` | `elmerr` | — | `a `type` binder is allowed only in a function's argument or result position, a record field, or a let annotation` | — | — | `a2b_letsig.elm` |
| 422 | `a2b_letsig_ok` | `a2b_letsig_ok` | `main` | `3` | — | — | `a2b_letsig_ok.elm` |
| 423 | `a2b_fieldpos` | `a2b_fieldpos` | `main` | `"1\|x"` | — | — | `a2b_fieldpos.elm` |
| 424 | `a2b_fieldalias` | `a2b_fieldalias` | `main` | `"1\|x"` | — | — | `a2b_fieldalias.elm` |
| 425 | `a2b_fieldarg` | `a2b_fieldarg` | `main` | `"1\|x"` | — | — | `a2b_fieldarg.elm` |
| 426 | `a2b_resrec` | `a2b_resrec` | `main` | `"2\|x"` | — | — | `a2b_resrec.elm` |
| 427 | `a2b_fieldupdate` | `a2b_fieldupdate` | `main` | `"1\|x"` | — | — | `a2b_fieldupdate.elm` |
| 428 | `a2b_resarrow` | `a2b_resarrow` | `main` | `"7\|x"` | — | — | `a2b_resarrow.elm` |
| 429 | `a2b_fieldrigid` | `elmerr` | — | `cannot unify number with a` | — | — | `a2b_fieldrigid.elm` |
| 430 | `a2b_fieldshape` | `elmerr` | — | `missing field h` | — | — | `a2b_fieldshape.elm` |
| 431 | `a2b_fieldescape` | `elmerr` | — | `the polymorphic binder's type variable escapes its position` | — | — | `a2b_fieldescape.elm` |
| 432 | `a2b_resescape` | `elmerr` | — | `the polymorphic binder's type variable escapes its position` | — | — | `a2b_resescape.elm` |
| 433 | `a2b_holepoly` | `elmerr` | — | `cannot be closed over a shape containing a rigid type variable` | — | — | `a2b_holepoly.elm` |
| 434 | `a2b_polyunify` | `elmerr` | — | `a polymorphic type may not be unified` | — | — | `a2b_polyunify.elm` |
| 435 | `a2b_letpos` | `a2b_letpos` | `main` | `"1\|x"` | — | — | `a2b_letpos.elm` |
| 436 | `a2b_tuplefield` | `a2b_tuplefield` | `main` | `"1\|x"` | — | — | `a2b_tuplefield.elm` |
| 437 | `a2b_fieldpat` | `a2b_fieldpat` | `main` | `"1\|x"` | — | — | `a2b_fieldpat.elm` |
| 438 | `a2b_letgen` | `elmerr` | — | `a binding may not be let-generalized to a polytype` | — | — | `a2b_letgen.elm` |
| 439 | `a2b_letescape` | `elmerr` | — | `the polymorphic binder's type variable escapes its position` | — | — | `a2b_letescape.elm` |
| 440 | `a2b_tupleescape` | `elmerr` | — | `the polymorphic binder's type variable escapes its position` | — | — | `a2b_tupleescape.elm` |
| 441 | `a2b_letfieldval` | `elmerr` | — | `a polymorphic type may not be unified` | — | — | `a2b_letfieldval.elm` |
| 442 | `a2b_letgen_free` | `elmerr` | — | `annotation is too general` | — | — | `a2b_letgen_free.elm` |
| 443 | `a2b_modrec` | `a2b_modrec` | `main` | `"3\|x!!\|3\|y"` | — | — | `Records.elm` |
| 444 | `a2b_modrec_rigid` | `elmerr` | — | `cannot unify number with a` | — | — | `RefuseRigid.elm` |
| 445 | `a2b_modrec_alias` | `elmerr` | — | `a `type` binder is allowed only in a function's argument or result position, a record field, or a let annotation` | — | — | `RefuseAlias.elm` |
| 446 | `a3f_pkg_named` | `a3f_pkg_named` | `main` | `"3\|x!!"` | — | — | `a3f_pkg_named.elm` |
| 447 | `a3f_pkg_inline` | `a3f_pkg_inline` | `main` | `"3\|x!!"` | — | — | `a3f_pkg_inline.elm` |
| 448 | `a3f_pkg_result` | `a3f_pkg_result` | `main` | `"3\|x!!"` | — | — | `a3f_pkg_result.elm` |
| 449 | `a3f_pkg_hof` | `a3f_pkg_hof` | `main` | `"3"` | — | — | `a3f_pkg_hof.elm` |
| 450 | `a3f_pkg_direct` | `a3f_pkg_direct` | `main` | `"3\|x!!"` | — | — | `a3f_pkg_direct.elm` |
| 451 | `a3f_pkg_escape` | `elmerr` | — | `type variable a is rigid (from the signature) and cannot be unified with a -> a` | — | — | `a3f_pkg_escape.elm` |
| 452 | `a3f_pkg_rigid` | `elmerr` | — | `cannot unify number with a` | — | — | `a3f_pkg_rigid.elm` |
| 453 | `a3f_pkg_shape` | `elmerr` | — | `missing field extra` | — | — | `a3f_pkg_shape.elm` |
| 454 | `a3f_upd_inline` | `a3f_upd_inline` | `main` | `"3\|x!!"` | — | — | `a3f_upd_inline.elm` |
| 455 | `a3f_upd_rigid` | `elmerr` | — | `cannot unify number with a` | — | — | `a3f_upd_rigid.elm` |
| 456 | `a3f_example` | `a3f_example` | `main` | `"3\|x!!\|3\|y/3\|x!!\|3\|y/3\|x!!\|3\|y#3\|x!!\|3\|y"` | — | — | `Functors.elm` |
| 457 | `rank2_handler` | `rank2_handler` | `main` | `"/sum=(1 + 2)=>3;/greet=(<hi> ++ <!>)=>hi!;"` | — | — | `Handler.elm` |
| 458 | `rank2_flagship` | `rank2_flagship` | `main` | `"(1 + 2)\|(if (1 < 2) then 10 else 20)\|((1 + 2) < 4)\|(\\x -> (x + 3))"` | — | — | `StagedRank2.elm` |
| 459 | `rank2_openbinder_neg` | `elmerr` | — | `open code cannot be rendered: bind x first` | — | — | `rank2_openbinder_neg.elm` |
| 460 | `rank2_render_name` | `rank2_render_name` | `main` | `"2;1;0\|<hi>"` | — | — | `rank2_render_name.elm` |
| 461 | `letgen_rigid_launder` | `intreject` | — | `cannot unify number with a` | — | — | `letgen_rigid_launder.elm` |
| 462 | `letgen_alias_launder` | `intreject` | — | `cannot unify Int with String` | — | — | `letgen_alias_launder.elm` |
| 463 | `stagehook_main` | `stagehook` | `main` | `"20:30:0"` | `StageHookGen.emit stagehook_gen` | — | `stagehook_main.elm` |
| 464 | `stagehook_main` | `stagehooktwin` | `main` | `"20:30:0"` | — | — | `stagehook_main.elm` |
| 465 | `stagehook_main` | `stagetext` | `main` | `stagehookspec` | `StageHookGen.emit stagehook_gen` | — | `stagehook_main.elm` |
| 466 | `stagehook_main` | `stagedet` | `main` | `stagehookspec` | `StageHookGen.emit stagehook_gen` | — | `stagehook_main.elm` |
| 467 | `stagehook_bad` | `stagerefuse` | — | `type error at 4:1: cannot unify String with Int` | — | — | `stagehook_bad.elm` |
| 468 | `stagehook_nomod` | `stagerefuse` | — | `declares no `module <Name>` header` | — | — | `stagehook_nomod.elm` |
| 469 | `m1_stage` | `stagetypes` | `main` | `m1_stage` | `StageHookGen.emit stagehook_gen` | — | `m1_stage.elm` |
| 470 | `stagedinterp_main` | `stagedinterp` | `main` | `"3:10:7:104:9:true:512256000"` | — | — | `StagedMain.elm` |
| 471 | `stagedinterp_main` | `stagedinterptwin` | `main` | `"3:10:7:104:9:true:512256000"` | — | — | `StagedTwin.elm` |
| 472 | `stagedinterp_main` | `stagedinterpdet` | `main` | `StagedEmit` | — | — | `StagedMain.elm` |
| 473 | `stagedinterp_main` | `stageinterptext` | `main` | `StagedEmit` | `StagedEmit stagedinterp.module` | — | `StagedMain.elm` |
| 474 | `stagedtyped_main` | `stagedtyped` | `main` | `"3:10:7:104:9:true:512256000"` | — | — | `StagedTypedMain.elm` |
| 475 | `stagedtyped_main` | `stagedtypedtext` | `main` | `StagedTypedEmit` | `text StagedTypedEmit stagedtyped.module` | — | `StagedTypedMain.elm` |
| 476 | `stagedtyped_main` | `stagedtypeddet` | `main` | `StagedTypedEmit` | `det StagedTypedEmit` | — | `StagedTypedMain.elm` |
| 477 | `stagedtyped_oracle` | `stagedtypedoracle` | `main` | `"p1=ok:p2=ok:pb=ok:p3=ok:p4=ok:p5=ok:bench=ok"` | — | — | `StagedTypedOracle.elm` |
| 478 | `stagedtyped_open` | `stagedtypedopen` | — | `code cannot be rendered: bind x first` | `open code cannot be rendered: bind x first` | — | `StagedTypedMain.elm` |
| 479 | `links_main` | `linkstab` | `main` | `"/user/42\|user=/user/42=>42;search=/search/q/cat=>cat;"` | — | — | `LinksMain.elm` |
| 480 | `links_emit_text` | `linkstab` | `main` | `main` | `text LinksEmit links_emit.module` | — | `LinksMain.elm` |
| 481 | `links_det` | `linkstab` | `main` | `main` | `det LinksEmit` | — | `LinksMain.elm` |
| 482 | `links_oracle` | `linkstab` | `main` | `"user=ok:search=ok:link=ok"` | — | — | `LinksOracle.elm` |
| 483 | `links_mismatch` | `linkstab` | `main` | — | `refuse missing field user` | — | `links_mismatch.elm` |
| 484 | `links_notlist` | `linkstab` | `main` | — | `refuse cannot unify number with` | — | `links_notlist.elm` |
| 485 | `links_dup` | `linkstab` | `main` | — | `refuse a record field label must be defined once: `user` is defined twice` | — | `links_dup.elm` |
| 486 | `links_openrender` | `stagereject` | — | `open code cannot be rendered: bind n first` | — | — | `links_openrender.elm` |
| 487 | `links_rigid` | `stagereject` | — | `type variable a is rigid (from the signature) and cannot be unified with String` | — | — | `links_rigid.elm` |
| 488 | `router_app` | `routerstab` | `main` | `"user 42\|index\|2"` | `app` | — | `App.elm` |
| 489 | `router_types` | `routerstab` | `main` | `router_types` | `types` | — | `App.elm` |
| 490 | `router_main` | `routerstab` | `main` | `"user 42\|404\|user 42"` | `main` | — | `App.elm` |
| 491 | `router_emit_text` | `routerstab` | `main` | `main` | `text RouterEmit router_emit.module` | — | `App.elm` |
| 492 | `router_oracle` | `routerstab` | `main` | `"user=ok:index=ok:miss=ok:table=ok"` | `oracle` | — | `App.elm` |
| 493 | `router_det` | `routerstab` | `main` | `main` | `det RouterEmit` | — | `App.elm` |
| 494 | `router_mismatch` | `routerstab` | `main` | `main` | `refuse router_mismatch.elm unknown name: handleUserz` | — | `App.elm` |
| 495 | `router_badparam` | `routerstab` | `main` | `main` | `refuse1 router_badparam.elm cannot be written as a module` | — | `App.elm` |
| 496 | `router_duplabel` | `routerstab` | `main` | `main` | `refuse router_duplabel.elm a record field label must be defined once: `user` is defined twice` | — | `App.elm` |
| 497 | `letstar` | `expandrow` | — | `expected/letstar.txt` | — | — | `letstar.elm` |
| 498 | `argument` | `expandrow` | — | `expected/argument.txt` | — | — | `argument.elm` |
| 499 | `nesting` | `expandrow` | — | `expected/nesting.txt` | — | — | `nesting.elm` |
| 500 | `letplus` | `expandrow` | — | `expected/letplus.txt` | — | — | `letplus.elm` |
| 501 | `quotes` | `expandrow` | — | `expected/quotes.txt` | — | — | `quotes.elm` |
| 502 | `noedits` | `expandrow` | — | `expected/noedits.txt` | — | — | `noedits.elm` |
| 503 | `hole_synth_adt` | `holerow` | `main` | `"red"` | — | — | `hole_synth_adt.elm` |
| 504 | `hole_synth_record` | `holerow` | `main` | `"\|0"` | — | — | `hole_synth_record.elm` |
| 505 | `hole_synth_fun` | `holerow` | `main` | `0` | — | — | `hole_synth_fun.elm` |
| 506 | `hole_synth_deep` | `holerow` | `main` | `"0\|0"` | — | — | `hole_synth_deep.elm` |
| 507 | `hole_synth_value` | `holerow` | `main` | `0` | — | — | `hole_synth_value.elm` |
| 508 | `hole_unchecked` | `elmerr` | — | `cannot synthesize a term for a hole whose type is not determined by its context` | — | — | `hole_unchecked.elm` |
| 509 | `hole_undetermined` | `elmerr` | — | `cannot synthesize a term for a hole whose type is not determined by its context` | — | — | `hole_undetermined.elm` |
| 510 | `hole_rigid` | `elmerr` | — | `cannot synthesize a term at the rigid type variable` | — | — | `hole_rigid.elm` |
| 511 | `hole_toodeep` | `elmerr` | — | `cannot synthesize a term of type HoleToodeep.L1 after depth 3 - candidates tried: MkL1/1` | — | — | `hole_toodeep.elm` |
| 512 | `hole_never` | `elmerr` | — | `cannot synthesize a term of type Never after depth 3 - candidates tried: (none)` | — | — | `hole_never.elm` |
| 513 | `hole_quote` | `stagereject` | — | `a synthesis hole inside a quote is not supported yet (holesynth U2)` | — | — | `hole_quote.elm` |
| 514 | `hole_toodeep` | `m3row` | `main` | `0` | — | — | `hole_toodeep.elm` |
| 515 | `m3_refuse` | `m3reject` | — | ` + model: 0` | — | — | `m3_refuse.elm` |
| 516 | `hole_toodeep` | `m3det` | `main` | — | — | — | `hole_toodeep.elm` |
| 517 | `hole_rigid` | `m3reject` | — | `cannot synthesize a term at the rigid type variable` | — | — | `hole_rigid.elm` |
| 518 | `hole_undetermined` | `m3reject` | — | `cannot synthesize a term for a hole whose type is not determined by its context` | — | — | `hole_undetermined.elm` |
| 519 | `hole_toodeep` | `m3rdet` | `main` | — | — | — | `hole_toodeep.elm` |
| 520 | `m3_refuse` | `m3k` | — | — | — | — | `m3_refuse.elm` |
| 521 | `m3_refuse` | `m3seed` | — | — | — | — | `m3_refuse.elm` |
| 522 | `m3_refuse` | `m3bad` | — | — | — | — | `m3_refuse.elm` |
| 523 | `m3bench` | `m3bench` | — | — | — | — | — |
| 524 | `m1_handler` | `holerow` | `main` | `"x"` | — | — | `m1_handler.elm` |
| 525 | `m1_multifield` | `holerow` | `main` | `"ab"` | — | — | `m1_multifield.elm` |
| 526 | `m1_nested` | `holerow` | `main` | `"deep"` | — | — | `m1_nested.elm` |
| 527 | `m1_undetermined` | `elmerr` | — | `an annotation hole `_` is not determined by its definition's demands` | — | — | `m1_undetermined.elm` |
| 528 | `m1_rigid` | `elmerr` | — | `an annotation hole `_` cannot be closed over a shape containing a rigid type variable` | — | — | `m1_rigid.elm` |
| 529 | `m1_nonrow` | `elmerr` | — | `an annotation hole `_` was constrained to a type that is not a record row` | — | — | `m1_nonrow.elm` |
| 530 | `m1_twohole` | `elmerr` | — | `two annotation holes `_` would share a row; the interaction is refused` | — | — | `m1_twohole.elm` |
| 531 | `m1_conflicting` | `elmerr` | — | `cannot unify Int with String` | — | — | `m1_conflicting.elm` |
| 532 | `m1_extra_field` | `elmerr` | — | `missing field extra` | — | — | `m1_extra_field.elm` |
| 533 | `m1_unchecked` | `elmerr` | — | `an annotation hole `_` is not closed yet (M1 U2)` | — | — | `m1_unchecked.elm` |
| 534 | `dupfield` | `elmerr` | — | `a record field label must be defined once: `user` is defined twice` | — | — | `dupfield.elm` |
| 535 | `dupinsert` | `elmerr` | — | `a record field label must be defined once: `x` is defined twice` | — | — | `dupinsert.elm` |
| 536 | `adtcase` | `jsrun` | `main` | `13` | — | — | `adtcase.elm` |
| 537 | `adteval` | `jsrun` | `main` | `20` | — | — | `adteval.elm` |
| 538 | `appendres` | `jsrun` | `main` | `5` | — | — | `appendres.elm` |
| 539 | `applytwice` | `jsrun` | `main` | `12` | — | — | `applytwice.elm` |
| 540 | `arraybasic` | `jsrun` | `main` | `20799` | — | — | `arraybasic.elm` |
| 541 | `arraystress` | `jsrun` | `main` | `7947531` | — | — | `arraystress.elm` |
| 542 | `biglist` | `jsrun` | `main` | `2003000` | — | — | `biglist.elm` |
| 543 | `bitwise` | `jsrun` | `main` | `446` | — | — | `bitwise.elm` |
| 544 | `boolcase` | `jsrun` | `main` | `0` | — | — | `boolcase.elm` |
| 545 | `closure` | `jsrun` | `main` | `8` | — | — | `closure.elm` |
| 546 | `cmporder` | `jsrun` | `main` | `"LT GT EQ LT EQ LT GT EQ LT EQ LT EQ GT LT EQ LT LT EQ"` | — | — | `cmporder.elm` |
| 547 | `const` | `jsrun` | `answer` | `42` | — | — | `const.elm` |
| 548 | `countcase` | `jsrun` | `main` | `0` | — | — | `countcase.elm` |
| 549 | `crossref` | `jsrun` | `main` | `42` | — | — | `crossref.elm` |
| 550 | `curry` | `jsrun` | `main` | `3` | — | — | `curry.elm` |
| 551 | `d3row` | `jsrun` | `main` | `15` | — | — | `d3row.elm` |
| 552 | `dictbasic` | `jsrun` | `main` | `-1956` | — | — | `dictbasic.elm` |
| 553 | `dictstress` | `jsrun` | `main` | `1533354` | — | — | `dictstress.elm` |
| 554 | `div` | `jsrun` | `main` | `14` | — | — | `div.elm` |
| 555 | `eqlist` | `jsrun` | `main` | `true` | — | — | `eqlist.elm` |
| 556 | `extrec` | `jsrun` | `main` | `29` | — | — | `extrec.elm` |
| 557 | `floatcmp` | `jsrun` | `main` | `true` | — | — | `floatcmp.elm` |
| 558 | `floatdiv` | `jsrun` | `main` | `3.5` | — | — | `floatdiv.elm` |
| 559 | `floatineq` | `jsrun` | `main` | `true` | — | — | `floatineq.elm` |
| 560 | `floatmix` | `jsrun` | `main` | `3.5` | — | — | `floatmix.elm` |
| 561 | `floatpartial` | `jsrun` | `main` | `3.5` | — | — | `floatpartial.elm` |
| 562 | `hole_synth_adt` | `jsrun` | `main` | `"red"` | — | — | `hole_synth_adt.elm` |
| 563 | `hole_synth_deep` | `jsrun` | `main` | `"0\|0"` | — | — | `hole_synth_deep.elm` |
| 564 | `hole_synth_fun` | `jsrun` | `main` | `0` | — | — | `hole_synth_fun.elm` |
| 565 | `hole_synth_record` | `jsrun` | `main` | `"\|0"` | — | — | `hole_synth_record.elm` |
| 566 | `hole_synth_value` | `jsrun` | `main` | `0` | — | — | `hole_synth_value.elm` |
| 567 | `insrec` | `jsrun` | `main` | `105` | — | — | `insrec.elm` |
| 568 | `labelnarrow` | `jsrun` | `main` | `"7:42"` | — | — | `labelnarrow.elm` |
| 569 | `labeluser_ctor` | `jsrun` | `main` | `"x:y"` | — | — | `labeluser_ctor.elm` |
| 570 | `labeluser_type` | `jsrun` | `main` | `"5"` | — | — | `labeluser_type.elm` |
| 571 | `letcase` | `jsrun` | `main` | `4` | — | — | `letcase.elm` |
| 572 | `letclosure` | `jsrun` | `main` | `18` | — | — | `letclosure.elm` |
| 573 | `letdeeprec` | `jsrun` | `main` | `20000` | — | — | `letdeeprec.elm` |
| 574 | `letread` | `jsrun` | `main` | `-1` | — | — | `letread.elm` |
| 575 | `letstar` | `jsrun` | `andplus` | `42` | — | — | `letstar.elm` |
| 576 | `letstar` | `jsrun` | `main` | `42` | — | — | `letstar.elm` |
| 577 | `letstar` | `jsrun` | `shortcircuit` | `-1` | — | — | `letstar.elm` |
| 578 | `letstar_res` | `jsrun` | `andplus` | `42` | — | — | `letstar_res.elm` |
| 579 | `letstar_res` | `jsrun` | `main` | `42` | — | — | `letstar_res.elm` |
| 580 | `letstar_res` | `jsrun` | `shortcircuit` | `-1` | — | — | `letstar_res.elm` |
| 581 | `lexselftail` | `jsrun` | `main` | `500500` | — | — | `lexselftail.elm` |
| 582 | `liftcapconfl` | `jsrun` | `main` | `51` | — | — | `liftcapconfl.elm` |
| 583 | `liftcapconfl2` | `jsrun` | `main` | `51` | — | — | `liftcapconfl2.elm` |
| 584 | `liftcycshadows` | `jsrun` | `main` | `0` | — | — | `liftcycshadows.elm` |
| 585 | `liftdelegate` | `jsrun` | `main` | `5` | — | — | `liftdelegate.elm` |
| 586 | `liftdelegmut` | `jsrun` | `main` | `0` | — | — | `liftdelegmut.elm` |
| 587 | `liftdisjoint` | `jsrun` | `main` | `35` | — | — | `liftdisjoint.elm` |
| 588 | `liftdisjointshadow` | `jsrun` | `main` | `3` | — | — | `liftdisjointshadow.elm` |
| 589 | `liftenclosing` | `jsrun` | `main` | `100` | — | — | `liftenclosing.elm` |
| 590 | `liftfirstclass` | `jsrun` | `main` | `100` | — | — | `liftfirstclass.elm` |
| 591 | `liftfwd` | `jsrun` | `main` | `6` | — | — | `liftfwd.elm` |
| 592 | `liftfwdback` | `jsrun` | `main` | `6` | — | — | `liftfwdback.elm` |
| 593 | `liftfwdmix` | `jsrun` | `main` | `11` | — | — | `liftfwdmix.elm` |
| 594 | `liftmodfwd` | `jsrun` | `main` | `999` | — | — | `liftmodfwd.elm` |
| 595 | `liftmutual` | `jsrun` | `main` | `42` | — | — | `liftmutual.elm` |
| 596 | `liftnested` | `jsrun` | `main` | `1002` | — | — | `liftnested.elm` |
| 597 | `liftnestedfinal` | `jsrun` | `main` | `1002` | — | — | `liftnestedfinal.elm` |
| 598 | `liftnestedrec` | `jsrun` | `main` | `100` | — | — | `liftnestedrec.elm` |
| 599 | `liftnestedtuple` | `jsrun` | `main` | `1003` | — | — | `liftnestedtuple.elm` |
| 600 | `liftprelfwdfn` | `jsrun` | `main` | `1000` | — | — | `liftprelfwdfn.elm` |
| 601 | `liftprelude` | `jsrun` | `main` | `7` | — | — | `liftprelude.elm` |
| 602 | `liftpreludefwd` | `jsrun` | `main` | `2` | — | — | `liftpreludefwd.elm` |
| 603 | `liftrelaxleak` | `jsrun` | `main` | `999` | — | — | `liftrelaxleak.elm` |
| 604 | `liftself` | `jsrun` | `main` | `515` | — | — | `liftself.elm` |
| 605 | `liftseqcap` | `jsrun` | `main` | `2` | — | — | `liftseqcap.elm` |
| 606 | `liftshadow` | `jsrun` | `main` | `13` | — | — | `liftshadow.elm` |
| 607 | `liftstaycall` | `jsrun` | `main` | `702` | — | — | `liftstaycall.elm` |
| 608 | `liftstayfwd` | `jsrun` | `main` | `999` | — | — | `liftstayfwd.elm` |
| 609 | `listcase` | `jsrun` | `main` | `15` | — | — | `listcase.elm` |
| 610 | `m1_handler` | `jsrun` | `main` | `"x"` | — | — | `m1_handler.elm` |
| 611 | `m1_multifield` | `jsrun` | `main` | `"ab"` | — | — | `m1_multifield.elm` |
| 612 | `m1_nested` | `jsrun` | `main` | `"deep"` | — | — | `m1_nested.elm` |
| 613 | `mxint` | `jsrun` | `main` | `175` | — | — | `mxint.elm` |
| 614 | `mxstring` | `jsrun` | `main` | `"2:Ann, Bo\|Hi Ann!"` | — | — | `mxstring.elm` |
| 615 | `nested` | `jsrun` | `main` | `7` | — | — | `nested.elm` |
| 616 | `opvalue` | `jsrun` | `main` | `3` | — | — | `opvalue.elm` |
| 617 | `overapply` | `jsrun` | `main` | `10` | — | — | `overapply.elm` |
| 618 | `p2pad` | `jsrun` | `main` | `"11111111111111\|========================================\|    ab\|ab    "` | — | — | `p2pad.elm` |
| 619 | `partial` | `jsrun` | `main` | `8` | — | — | `partial.elm` |
| 620 | `patterns` | `jsrun` | `main` | `1151` | — | — | `patterns.elm` |
| 621 | `rank2_alpha` | `jsrun` | `main` | `1` | — | — | `rank2_alpha.elm` |
| 622 | `rank2_flagship` | `jsrun` | `main` | `"(1 + 2)\|(if (1 < 2) then 10 else 20)\|((1 + 2) < 4)\|(\\x -> (x + 3))"` | — | — | `StagedRank2.elm` |
| 623 | `rank2_handler` | `jsrun` | `main` | `"/sum=(1 + 2)=>3;/greet=(<hi> ++ <!>)=>hi!;"` | — | — | `Handler.elm` |
| 624 | `rank2_id` | `jsrun` | `main` | `"1\|x"` | — | — | `rank2_id.elm` |
| 625 | `rank2_nested` | `jsrun` | `main` | `2` | — | — | `rank2_nested.elm` |
| 626 | `rank2_render_name` | `jsrun` | `main` | `"2;1;0\|<hi>"` | — | — | `rank2_render_name.elm` |
| 627 | `rank2_spec` | `jsrun` | `main` | `"1\|x"` | — | — | `rank2_spec.elm` |
| 628 | `recalias` | `jsrun` | `main` | `33` | — | — | `recalias.elm` |
| 629 | `records` | `jsrun` | `main` | `40` | — | — | `records.elm` |
| 630 | `refutpos` | `jsrun` | `main` | `5` | — | — | `refutpos.elm` |
| 631 | `resultmaybe` | `jsrun` | `main` | `"42 7 12 N 1 0 7 N 123 O42 E 9 5 O42 E E4 77 N O8 E 1 0 O6"` | — | — | `resultmaybe.elm` |
| 632 | `rowgadt_eval` | `jsrun` | `main` | `[cons 1 . true]` | — | — | `rowgadt_eval.elm` |
| 633 | `rowgadt_fsm` | `jsrun` | `main` | `"open:42"` | — | — | `rowgadt_fsm.elm` |
| 634 | `rowgadt_fsm_nested` | `jsrun` | `main` | `"open:42"` | — | — | `rowgadt_fsm_nested.elm` |
| 635 | `rowgadt_het` | `jsrun` | `main` | `"hi3"` | — | — | `rowgadt_het.elm` |
| 636 | `rowgadt_l3i` | `jsrun` | `main` | `"3"` | — | — | `rowgadt_l3i.elm` |
| 637 | `rowgadt_l3iii` | `jsrun` | `main` | `1` | — | — | `rowgadt_l3iii.elm` |
| 638 | `rowgadt_lvar` | `jsrun` | `main` | `"(1 + x)"` | — | — | `rowgadt_lvar.elm` |
| 639 | `rowpoly` | `jsrun` | `main` | `34` | — | — | `rowpoly.elm` |
| 640 | `rtl1` | `jsrun` | `main` | `7` | — | — | `rtl1.elm` |
| 641 | `rtl2` | `jsrun` | `main` | `-7` | — | — | `rtl2.elm` |
| 642 | `scopedup` | `jsrun` | `main` | `17` | — | — | `scopedup.elm` |
| 643 | `selfqual` | `jsrun` | `main` | `42` | — | — | `selfqual.elm` |
| 644 | `setops` | `jsrun` | `main` | `168` | — | — | `setops.elm` |
| 645 | `shortcircuit` | `jsrun` | `main` | `1` | — | — | `shortcircuit.elm` |
| 646 | `stageemit` | `jsrun` | `main` | `"hello, world!"` | — | — | `stageemit.elm` |
| 647 | `strings` | `jsrun` | `main` | `"6:5:x, y, z"` | — | — | `strings.elm` |
| 648 | `subpartial` | `jsrun` | `main` | `2` | — | — | `subpartial.elm` |
| 649 | `strings` | `jsfallback` | `main` | `"6:5:x, y, z"` | — | — | `strings.elm` |
| 650 | `records` | `jsfallback` | `main` | `40` | — | — | `records.elm` |
| 651 | `listcase` | `jsfallback` | `main` | `15` | — | — | `listcase.elm` |
| 652 | `adtcase` | `jsfallback` | `main` | `13` | — | — | `adtcase.elm` |
| 653 | `arraybasic` | `jsfallback` | `main` | `20799` | — | — | `arraybasic.elm` |
| 654 | `taildeep` | `jsfallback` | `main` | `10000000` | — | — | `taildeep.elm` |
| 655 | `tailswap` | `jsfallback` | `main` | `21` | — | — | `tailswap.elm` |
| 656 | `wasm2int` | `jsfallback` | `main` | `42` | — | — | `wasm2int.elm` |
| 657 | `wasm2string` | `jsfallback` | `main` | `6` | — | — | `wasm2string.elm` |
| 658 | `wasm2import` | `jsfallback` | `main` | `true` | — | — | `wasm2import.elm` |
| 659 | `wasm2record` | `jsfallback` | `main` | `true` | — | — | `wasm2record.elm` |
| 660 | `wasm2cons` | `jsfallback` | `main` | `true` | — | — | `wasm2cons.elm` |
| 661 | `wasm2adt` | `jsfallback` | `main` | `true` | — | — | `wasm2adt.elm` |
| 662 | `adteval` | `jsfallback` | `main` | `20` | — | — | `adteval.elm` |
| 663 | `appendres` | `jsfallback` | `main` | `5` | — | — | `appendres.elm` |
| 664 | `applytwice` | `jsfallback` | `main` | `12` | — | — | `applytwice.elm` |
| 665 | `arraystress` | `jsfallback` | `main` | `7947531` | — | — | `arraystress.elm` |
| 666 | `biglist` | `jsfallback` | `main` | `2003000` | — | — | `biglist.elm` |
| 667 | `bitwise` | `jsfallback` | `main` | `446` | — | — | `bitwise.elm` |
| 668 | `boolcase` | `jsfallback` | `main` | `0` | — | — | `boolcase.elm` |
| 669 | `closure` | `jsfallback` | `main` | `8` | — | — | `closure.elm` |
| 670 | `cmporder` | `jsfallback` | `main` | `"LT GT EQ LT EQ LT GT EQ LT EQ LT EQ GT LT EQ LT LT EQ"` | — | — | `cmporder.elm` |
| 671 | `const` | `jsfallback` | `answer` | `42` | — | — | `const.elm` |
| 672 | `countcase` | `jsfallback` | `main` | `0` | — | — | `countcase.elm` |
| 673 | `crossref` | `jsfallback` | `main` | `42` | — | — | `crossref.elm` |
| 674 | `curry` | `jsfallback` | `main` | `3` | — | — | `curry.elm` |
| 675 | `d3row` | `jsfallback` | `main` | `15` | — | — | `d3row.elm` |
| 676 | `dictbasic` | `jsfallback` | `main` | `-1956` | — | — | `dictbasic.elm` |
| 677 | `dictstress` | `jsfallback` | `main` | `1533354` | — | — | `dictstress.elm` |
| 678 | `div` | `jsfallback` | `main` | `14` | — | — | `div.elm` |
| 679 | `eqlist` | `jsfallback` | `main` | `true` | — | — | `eqlist.elm` |
| 680 | `extrec` | `jsfallback` | `main` | `29` | — | — | `extrec.elm` |
| 681 | `floatcmp` | `jsfallback` | `main` | `true` | — | — | `floatcmp.elm` |
| 682 | `floatdiv` | `jsfallback` | `main` | `3.5` | — | — | `floatdiv.elm` |
| 683 | `floatineq` | `jsfallback` | `main` | `true` | — | — | `floatineq.elm` |
| 684 | `floatmix` | `jsfallback` | `main` | `3.5` | — | — | `floatmix.elm` |
| 685 | `floatpartial` | `jsfallback` | `main` | `3.5` | — | — | `floatpartial.elm` |
| 686 | `hole_synth_adt` | `jsfallback` | `main` | `"red"` | — | — | `hole_synth_adt.elm` |
| 687 | `hole_synth_deep` | `jsfallback` | `main` | `"0\|0"` | — | — | `hole_synth_deep.elm` |
| 688 | `hole_synth_fun` | `jsfallback` | `main` | `0` | — | — | `hole_synth_fun.elm` |
| 689 | `hole_synth_record` | `jsfallback` | `main` | `"\|0"` | — | — | `hole_synth_record.elm` |
| 690 | `hole_synth_value` | `jsfallback` | `main` | `0` | — | — | `hole_synth_value.elm` |
| 691 | `insrec` | `jsfallback` | `main` | `105` | — | — | `insrec.elm` |
| 692 | `labelnarrow` | `jsfallback` | `main` | `"7:42"` | — | — | `labelnarrow.elm` |
| 693 | `labeluser_ctor` | `jsfallback` | `main` | `"x:y"` | — | — | `labeluser_ctor.elm` |
| 694 | `labeluser_type` | `jsfallback` | `main` | `"5"` | — | — | `labeluser_type.elm` |
| 695 | `letcase` | `jsfallback` | `main` | `4` | — | — | `letcase.elm` |
| 696 | `letclosure` | `jsfallback` | `main` | `18` | — | — | `letclosure.elm` |
| 697 | `letdeeprec` | `jsfallback` | `main` | `20000` | — | — | `letdeeprec.elm` |
| 698 | `letread` | `jsfallback` | `main` | `-1` | — | — | `letread.elm` |
| 699 | `letstar` | `jsfallback` | `andplus` | `42` | — | — | `letstar.elm` |
| 700 | `letstar` | `jsfallback` | `main` | `42` | — | — | `letstar.elm` |
| 701 | `letstar` | `jsfallback` | `shortcircuit` | `-1` | — | — | `letstar.elm` |
| 702 | `letstar_res` | `jsfallback` | `andplus` | `42` | — | — | `letstar_res.elm` |
| 703 | `letstar_res` | `jsfallback` | `main` | `42` | — | — | `letstar_res.elm` |
| 704 | `letstar_res` | `jsfallback` | `shortcircuit` | `-1` | — | — | `letstar_res.elm` |
| 705 | `lexselftail` | `jsfallback` | `main` | `500500` | — | — | `lexselftail.elm` |
| 706 | `liftcapconfl` | `jsfallback` | `main` | `51` | — | — | `liftcapconfl.elm` |
| 707 | `liftcapconfl2` | `jsfallback` | `main` | `51` | — | — | `liftcapconfl2.elm` |
| 708 | `liftcycshadows` | `jsfallback` | `main` | `0` | — | — | `liftcycshadows.elm` |
| 709 | `liftdelegate` | `jsfallback` | `main` | `5` | — | — | `liftdelegate.elm` |
| 710 | `liftdelegmut` | `jsfallback` | `main` | `0` | — | — | `liftdelegmut.elm` |
| 711 | `liftdisjoint` | `jsfallback` | `main` | `35` | — | — | `liftdisjoint.elm` |
| 712 | `liftdisjointshadow` | `jsfallback` | `main` | `3` | — | — | `liftdisjointshadow.elm` |
| 713 | `liftenclosing` | `jsfallback` | `main` | `100` | — | — | `liftenclosing.elm` |
| 714 | `liftfirstclass` | `jsfallback` | `main` | `100` | — | — | `liftfirstclass.elm` |
| 715 | `liftfwd` | `jsfallback` | `main` | `6` | — | — | `liftfwd.elm` |
| 716 | `liftfwdback` | `jsfallback` | `main` | `6` | — | — | `liftfwdback.elm` |
| 717 | `liftfwdmix` | `jsfallback` | `main` | `11` | — | — | `liftfwdmix.elm` |
| 718 | `liftmodfwd` | `jsfallback` | `main` | `999` | — | — | `liftmodfwd.elm` |
| 719 | `liftmutual` | `jsfallback` | `main` | `42` | — | — | `liftmutual.elm` |
| 720 | `liftnested` | `jsfallback` | `main` | `1002` | — | — | `liftnested.elm` |
| 721 | `liftnestedfinal` | `jsfallback` | `main` | `1002` | — | — | `liftnestedfinal.elm` |
| 722 | `liftnestedrec` | `jsfallback` | `main` | `100` | — | — | `liftnestedrec.elm` |
| 723 | `liftnestedtuple` | `jsfallback` | `main` | `1003` | — | — | `liftnestedtuple.elm` |
| 724 | `liftprelfwdfn` | `jsfallback` | `main` | `1000` | — | — | `liftprelfwdfn.elm` |
| 725 | `liftprelude` | `jsfallback` | `main` | `7` | — | — | `liftprelude.elm` |
| 726 | `liftpreludefwd` | `jsfallback` | `main` | `2` | — | — | `liftpreludefwd.elm` |
| 727 | `liftrelaxleak` | `jsfallback` | `main` | `999` | — | — | `liftrelaxleak.elm` |
| 728 | `liftself` | `jsfallback` | `main` | `515` | — | — | `liftself.elm` |
| 729 | `liftseqcap` | `jsfallback` | `main` | `2` | — | — | `liftseqcap.elm` |
| 730 | `liftshadow` | `jsfallback` | `main` | `13` | — | — | `liftshadow.elm` |
| 731 | `liftstaycall` | `jsfallback` | `main` | `702` | — | — | `liftstaycall.elm` |
| 732 | `liftstayfwd` | `jsfallback` | `main` | `999` | — | — | `liftstayfwd.elm` |
| 733 | `m1_handler` | `jsfallback` | `main` | `"x"` | — | — | `m1_handler.elm` |
| 734 | `m1_multifield` | `jsfallback` | `main` | `"ab"` | — | — | `m1_multifield.elm` |
| 735 | `m1_nested` | `jsfallback` | `main` | `"deep"` | — | — | `m1_nested.elm` |
| 736 | `mxint` | `jsfallback` | `main` | `175` | — | — | `mxint.elm` |
| 737 | `mxstring` | `jsfallback` | `main` | `"2:Ann, Bo\|Hi Ann!"` | — | — | `mxstring.elm` |
| 738 | `nested` | `jsfallback` | `main` | `7` | — | — | `nested.elm` |
| 739 | `opvalue` | `jsfallback` | `main` | `3` | — | — | `opvalue.elm` |
| 740 | `overapply` | `jsfallback` | `main` | `10` | — | — | `overapply.elm` |
| 741 | `p2pad` | `jsfallback` | `main` | `"11111111111111\|========================================\|    ab\|ab    "` | — | — | `p2pad.elm` |
| 742 | `partial` | `jsfallback` | `main` | `8` | — | — | `partial.elm` |
| 743 | `patterns` | `jsfallback` | `main` | `1151` | — | — | `patterns.elm` |
| 744 | `rank2_alpha` | `jsfallback` | `main` | `1` | — | — | `rank2_alpha.elm` |
| 745 | `rank2_flagship` | `jsfallback` | `main` | `"(1 + 2)\|(if (1 < 2) then 10 else 20)\|((1 + 2) < 4)\|(\\x -> (x + 3))"` | — | — | `StagedRank2.elm` |
| 746 | `rank2_handler` | `jsfallback` | `main` | `"/sum=(1 + 2)=>3;/greet=(<hi> ++ <!>)=>hi!;"` | — | — | `Handler.elm` |
| 747 | `rank2_id` | `jsfallback` | `main` | `"1\|x"` | — | — | `rank2_id.elm` |
| 748 | `rank2_nested` | `jsfallback` | `main` | `2` | — | — | `rank2_nested.elm` |
| 749 | `rank2_render_name` | `jsfallback` | `main` | `"2;1;0\|<hi>"` | — | — | `rank2_render_name.elm` |
| 750 | `rank2_spec` | `jsfallback` | `main` | `"1\|x"` | — | — | `rank2_spec.elm` |
| 751 | `recalias` | `jsfallback` | `main` | `33` | — | — | `recalias.elm` |
| 752 | `refutpos` | `jsfallback` | `main` | `5` | — | — | `refutpos.elm` |
| 753 | `resultmaybe` | `jsfallback` | `main` | `"42 7 12 N 1 0 7 N 123 O42 E 9 5 O42 E E4 77 N O8 E 1 0 O6"` | — | — | `resultmaybe.elm` |
| 754 | `rowgadt_eval` | `jsfallback` | `main` | `[cons 1 . true]` | — | — | `rowgadt_eval.elm` |
| 755 | `rowgadt_fsm` | `jsfallback` | `main` | `"open:42"` | — | — | `rowgadt_fsm.elm` |
| 756 | `rowgadt_fsm_nested` | `jsfallback` | `main` | `"open:42"` | — | — | `rowgadt_fsm_nested.elm` |
| 757 | `rowgadt_het` | `jsfallback` | `main` | `"hi3"` | — | — | `rowgadt_het.elm` |
| 758 | `rowgadt_l3i` | `jsfallback` | `main` | `"3"` | — | — | `rowgadt_l3i.elm` |
| 759 | `rowgadt_l3iii` | `jsfallback` | `main` | `1` | — | — | `rowgadt_l3iii.elm` |
| 760 | `rowgadt_lvar` | `jsfallback` | `main` | `"(1 + x)"` | — | — | `rowgadt_lvar.elm` |
| 761 | `rowpoly` | `jsfallback` | `main` | `34` | — | — | `rowpoly.elm` |
| 762 | `rtl1` | `jsfallback` | `main` | `7` | — | — | `rtl1.elm` |
| 763 | `rtl2` | `jsfallback` | `main` | `-7` | — | — | `rtl2.elm` |
| 764 | `scopedup` | `jsfallback` | `main` | `17` | — | — | `scopedup.elm` |
| 765 | `selfqual` | `jsfallback` | `main` | `42` | — | — | `selfqual.elm` |
| 766 | `setops` | `jsfallback` | `main` | `168` | — | — | `setops.elm` |
| 767 | `shortcircuit` | `jsfallback` | `main` | `1` | — | — | `shortcircuit.elm` |
| 768 | `stageemit` | `jsfallback` | `main` | `"hello, world!"` | — | — | `stageemit.elm` |
| 769 | `subpartial` | `jsfallback` | `main` | `2` | — | — | `subpartial.elm` |
| 770 | `a3_given_parked` | `elmerr` | — | `a `given` constraint inside a polymorphic `type` binder is parked (A2b)` | — | — | `a3_given_parked.elm` |
| 771 | `a3_given_show` | `givenrow` | `main` | `"7!"` | — | — | `a3_given_show.elm` |
| 772 | `a3_given_decode` | `givenrow` | `main` | `"40"` | — | — | `a3_given_decode.elm` |
| 773 | `a3_given_here` | `givenrow` | `main` | `42` | — | — | `a3_given_here.elm` |
| 774 | `a3_given_ambig` | `givenreject` | — | `ambiguous instance for A3GivenAmbiglib.Show a: A3GivenAmbig, A3GivenAmbiglib` | — | — | `a3_given_ambig.elm` |
| 775 | `a3_given_none` | `elmerr` | — | `no instance for A3GivenNone.Decode a` | — | — | `a3_given_none.elm` |
| 776 | `a3_given_wrong` | `elmerr` | — | `no instance for A3GivenWrong.Show Bool matches A3GivenWrong.showInt : A3GivenWrong.Show Int` | — | — | `a3_given_wrong.elm` |
| 777 | `a3_given_rank2` | `elmerr` | — | `a `type` binder is allowed only in a function's argument or result position, a record field, or a let annotation` | — | — | `a3_given_rank2.elm` |
| 778 | `a3_given_wildcard` | `givenreject` | — | `no instance for A3GivenWildcard.Show a` | — | — | `a3_given_wildcard.elm` |
| 779 | `given_alt` | `given_alt` | `main` | `"7\|none"` | — | — | `GivenAlt.elm` |
| 780 | `given_codec` | `given_codec` | `main` | `"42\|hi"` | — | — | `GivenCodec.elm` |
| 781 | `given_codec_parametric` | `elmerr` | — | `no instance for GivenCodecParametric.Codec a` | — | — | `GivenCodecParametric.elm` |
| 782 | `hkt_id` | `run` | `main` | `"ok"` | — | — | `hkt_id.elm` |
| 783 | `hkt_wrap` | `run` | `main` | `"5"` | — | — | `hkt_wrap.elm` |
| 784 | `hkt_param` | `run` | `main` | `"1:2"` | — | — | `hkt_param.elm` |
| 785 | `hkt_flip` | `run` | `main` | `"1"` | — | — | `hkt_flip.elm` |
| 786 | `hkt_alias` | `run` | `main` | `"1"` | — | — | `hkt_alias.elm` |
| 787 | `hkt_arity` | `elmerr` | — | `f is applied to 1 argument and to 2` | — | — | `hkt_arity.elm` |
| 788 | `hkt_role` | `elmerr` | — | `type Bad gives f two kind roles: it is applied as a type constructor and used as a record tail` | — | — | `hkt_role.elm` |
| 789 | `hkt_typepos` | `elmerr` | — | `f is applied as a type constructor elsewhere in this annotation and cannot also be used as a type` | — | — | `hkt_typepos.elm` |
| 790 | `hkt_domain` | `elmerr` | — | `a type constructor variable may not take a constructor variable as an argument` | — | — | `hkt_domain.elm` |
| 791 | `hkt_binder` | `run` | `main` | `"ok"` | — | — | `hkt_binder.elm` |
| 792 | `hkt_binder_arity` | `elmerr` | — | `f is applied to 1 argument and to 2` | — | — | `hkt_binder_arity.elm` |
| 793 | `hkt_binder_typepos` | `elmerr` | — | `f is applied as a type constructor elsewhere in this annotation and cannot also be used as a type` | — | — | `hkt_binder_typepos.elm` |
| 794 | `hkt_binder_rigid` | `elmerr` | — | `type variable a is rigid (from the signature) and cannot be unified with List` | — | — | `hkt_binder_rigid.elm` |
| 795 | `hkt_binder_escape` | `elmerr` | — | `the polymorphic binder's type variable escapes its position` | — | — | `hkt_binder_escape.elm` |
| 796 | `hkt_binder_arity2` | `run` | `main` | `"1"` | — | — | `hkt_binder_arity2.elm` |
| 797 | `hkt_wrongarg` | `elmerr` | — | `Int is a type, not a type constructor: Wrapped's parameter f expects Type -> Type` | — | — | `hkt_wrongarg.elm` |
| 798 | `hkt_overapply` | `elmerr` | — | `f has kind Type -> Type but is applied to 2 arguments` | — | — | `hkt_overapply.elm` |
| 799 | `hkt_mismatch` | `elmerr` | — | `cannot unify Prelude.Maybe with List` | — | — | `hkt_mismatch.elm` |
| 800 | `hkt_functor_list` | `run` | `main` | `"1,2"` | — | — | `hkt_functor_list.elm` |
| 801 | `hkt_functor_maybe` | `run` | `main` | `"7"` | — | — | `hkt_functor_maybe.elm` |
| 802 | `hkt_functor_wrongarity` | `elmerr` | — | `Map has kind Type -> Type -> Type but Functor's parameter f expects Type -> Type` | — | — | `hkt_functor_wrongarity.elm` |
| 803 | `hkt_functor_wrongtype` | `elmerr` | — | `cannot unify List Int with Prelude.Maybe number` | — | — | `hkt_functor_wrongtype.elm` |
| 804 | `hkt_functor_ambig` | `elmerr` | — | `ambiguous instance for HktFunctorAmbig.Functor a: HktFunctorAmbig, HktFunctorAmbig` | — | — | `hkt_functor_ambig.elm` |
| 805 | `hkt_peruse` | `run` | `main` | `"2\|s"` | — | — | `hkt_peruse.elm` |
| 806 | `hkt_noarity` | `elmerr` | — | `cannot unify number with List Int Int` | — | — | `hkt_noarity.elm` |
| 807 | `hkt_partial_saturated` | `elmerr` | — | `List is a type, not a type constructor: Functor's parameter f expects Type -> Type` | — | — | `hkt_partial_saturated.elm` |
| 808 | `hkt_partial_overapply` | `elmerr` | — | `cannot unify a with HktPartialOverapply.Const Int String` | — | — | `hkt_partial_overapply.elm` |
| 809 | `hkt_example` | `hkt_example` | `main` | `"1,2\|6,8"` | — | — | `Functor.elm` |
| 810 | `lens_example` | `lens_example` | `main` | `"36\|7\|37\|36\|jo!\|TTTTTTT\|n=36"` | — | — | `LensExample.elm` |
| 811 | `lens_dict_proj` | `lens_dict_proj` | `main` | `"42\|42\|7"` | — | — | `lens_dict_proj.elm` |
| 812 | `lens_dict_case` | `lens_dict_case` | `main` | `"36"` | — | — | `lens_dict_case.elm` |
| 813 | `lens_view_const` | `lens_view_const` | `main` | `"ada\|ada\|36"` | — | — | `lens_view_const.elm` |
| 814 | `aliassador_case` | `aliasrun` | `main` | `"7"` | — | — | `aliassador_case.elm` |
| 815 | `aliassador_funarg` | `aliasrun` | `main` | `"3"` | — | — | `aliassador_funarg.elm` |
| 816 | `aliassador_wild` | `aliasrun` | `main` | `"3"` | — | — | `aliassador_wild.elm` |
| 817 | `aliassador_poly` | `aliasrun` | `main` | `"42"` | — | — | `aliassador_poly.elm` |
| 818 | `aliassador_xmod` | `aliasrun2` | `main` | `"5"` | — | — | `aliassador_xmod.elm` |
| 819 | `aliassador_xqualrun` | `aliasrun2` | `main` | `"5"` | — | — | `aliassador_xqualrun.elm` |
| 820 | `aliassador_nest` | `aliasreject` | — | `the record-alias constructor `C` carries no tag to test` | — | — | `aliassador_nest.elm` |
| 821 | `aliassador_xqual` | `aliasreject` | — | `unknown name: AliassadorXaux.W` | — | — | `aliassador_xqual.elm` |
| 822 | `aliassador_xas` | `aliasreject` | — | `unknown name: Y.W` | — | — | `aliassador_xas.elm` |
| 823 | `gadtrec` | `elmerr` | — | `the result type of constructor `Mk` is not `T`` | — | — | `gadtrec.elm` |
| 824 | `gadtrec_alias` | `elmerr` | — | `the result type of constructor `Mk` is not `T`` | — | — | `gadtrec_alias.elm` |

---
Generated from `tests/elm-fixtures/run-elm-gate.sh`; 824 checks.
