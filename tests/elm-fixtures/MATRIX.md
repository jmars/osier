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

**668 registered checks.** Run from the repo root, the gate prints
`PASS=668 FAIL=0` on the frozen artifact. `docs/research/osier-paper.md`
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
| `jsrun` | `jsrun` | the fixture was compiled a SECOND time through the JS backend at the lane's one value model (`OSIER_BACKEND=js QBE_WORDWIDTH=32`, PHASE 2b) and run by `node` against the SAME `expected` its native twin checks in that run — the w32 word model's end-to-end proof, and the arm's first row also runs the boundary probe. The list is a MEASURED sweep list, never "every native row" (a compile refusal kills the whole js batch), so it widens by re-measuring |
| `jsfallback` | `jsfallback` | the same artifact down the host's no-WebAssembly path (`tools/wasm/wasm-fallback.sh` sidecar + `OSIER_NO_WASM=1`); the arm's first row proves the override is honoured by requiring a loud refusal with the sidecar absent |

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
| 37 | `p4slotgap` | `run` | `main` | `43` | — | — | `p4slotgap.elm` |
| 38 | `affince` | `run` | `main` | `376` | — | — | `affince.elm` |
| 39 | `affince` | `run` | `relink` | `15` | — | — | `affince.elm` |
| 40 | `affince` | `run` | `maphead` | `36` | — | — | `affince.elm` |
| 41 | `affince` | `run` | `trunc` | `30` | — | — | `affince.elm` |
| 42 | `affince` | `run` | `shared` | `37` | — | — | `affince.elm` |
| 43 | `affince` | `run` | `callarg` | `10` | — | — | `affince.elm` |
| 44 | `affince` | `run` | `emptyArg` | `4` | — | — | `affince.elm` |
| 45 | `affince` | `run` | `consTail` | `10` | — | — | `affince.elm` |
| 46 | `affince` | `run` | `deep` | `231` | — | — | `affince.elm` |
| 47 | `lexselftail` | `run` | `main` | `500500` | — | — | `lexselftail.elm` |
| 48 | `applytwice` | `run` | `main` | `12` | — | — | `applytwice.elm` |
| 49 | `countdown` | `run` | `countdown` | `0` | `100000` | — | `countdown.elm` |
| 50 | `eqlist` | `run` | `main` | `true` | — | — | `eqlist.elm` |
| 51 | `const` | `run` | `answer` | `42` | — | — | `const.elm` |
| 52 | `partial` | `run` | `main` | `8` | — | — | `partial.elm` |
| 53 | `subpartial` | `run` | `main` | `2` | — | — | `subpartial.elm` |
| 54 | `overapply` | `run` | `main` | `10` | — | — | `overapply.elm` |
| 55 | `part3` | `run` | `main` | `204616770` | — | — | `part3.elm` |
| 56 | `curry` | `run` | `main` | `3` | — | — | `curry.elm` |
| 57 | `opvalue` | `run` | `main` | `3` | — | — | `opvalue.elm` |
| 58 | `crossref` | `run` | `main` | `42` | — | — | `crossref.elm` |
| 59 | `selfqual` | `run` | `main` | `42` | — | — | `selfqual.elm` |
| 60 | `listcase` | `run` | `main` | `15` | — | — | `listcase.elm` |
| 61 | `adteval` | `run` | `main` | `20` | — | — | `adteval.elm` |
| 62 | `adtcase` | `run` | `main` | `13` | — | — | `adtcase.elm` |
| 63 | `letcase` | `run` | `main` | `4` | — | — | `letcase.elm` |
| 64 | `countcase` | `run` | `main` | `0` | — | — | `countcase.elm` |
| 65 | `symeq` | `run` | `main` | `1` | — | — | `symeq.elm` |
| 66 | `fdstream` | `run` | `main` | `1` | — | — | `fdstream.elm` |
| 67 | `patterns` | `run` | `main` | `1151` | — | — | `patterns.elm` |
| 68 | `boolcase` | `run` | `main` | `0` | — | — | `boolcase.elm` |
| 69 | `records` | `run` | `main` | `40` | — | — | `records.elm` |
| 70 | `shortcircuit` | `run` | `main` | `1` | — | — | `shortcircuit.elm` |
| 71 | `biglist` | `run` | `main` | `2003000` | — | — | `biglist.elm` |
| 72 | `strings` | `run` | `main` | `"5:6:5:5:x, y, z\|abc\|él,éllo,lo,5,2:3,5,héLLo,h\|éllo\|3\|3\|97,128,98\|2\|2\|8322,130\|2\|97,226\|97/128,98\|128\|3\|2"` | — | — | `strings.elm` |
| 73 | `multimod` | `run2` | `main` | `42` | — | — | `multimod.elm` |
| 74 | `floatlit` | `run` | `main` | `2.0` | — | — | `floatlit.elm` |
| 75 | `floatarith` | `run` | `main` | `4.0` | — | — | `floatarith.elm` |
| 76 | `floatdiv` | `run` | `main` | `3.5` | — | — | `floatdiv.elm` |
| 77 | `floatmix` | `run` | `main` | `3.5` | — | — | `floatmix.elm` |
| 78 | `floatcmp` | `run` | `main` | `true` | — | — | `floatcmp.elm` |
| 79 | `floatfun` | `run` | `area` | `12.0` | `2.0` | — | `floatfun.elm` |
| 80 | `floatpartial` | `run` | `main` | `3.5` | — | — | `floatpartial.elm` |
| 81 | `floatineq` | `run` | `main` | `true` | — | — | `floatineq.elm` |
| 82 | `tofloatexp` | `intproc` | `e6022` | `0\|"6.022e+23"\|` | — | — | `tofloatexp.elm` |
| 83 | `tofloatexp` | `intproc` | `eneg7` | `0\|"1e-7"\|` | — | — | `tofloatexp.elm` |
| 84 | `tofloatexp` | `intproc` | `denormal` | `0\|"4.9406564584124655e-16"\|` | — | — | `tofloatexp.elm` |
| 85 | `tofloatexp` | `intproc` | `negfrac` | `0\|"-0.0025"\|` | — | — | `tofloatexp.elm` |
| 86 | `tofloatexp` | `intproc` | `plain` | `0\|"1.602177"\|` | — | — | `tofloatexp.elm` |
| 87 | `tofloatexp` | `intproc` | `bigexp` | `0\|"1e+22 1e+23"\|` | — | — | `tofloatexp.elm` |
| 88 | `tofloatexp` | `intproc` | `tinyexp` | `0\|"1e-22"\|` | — | — | `tofloatexp.elm` |
| 89 | `tofloatexp` | `intproc` | `bits` | `0\|"ok ok ok ok ok ok ok ok"\|` | — | — | `tofloatexp.elm` |
| 90 | `tofloatexp` | `intproc` | `rejects` | `0\|"Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing"\|` | — | — | `tofloatexp.elm` |
| 91 | `typelit` | `intproc` | `floatarg` | `0\|4.0\|` | — | — | `typelit.elm` |
| 92 | `typelit` | `intproc` | `intarg` | `0\|4\|` | — | — | `typelit.elm` |
| 93 | `typelit` | `intproc` | `flexlit` | `0\|3\|` | — | — | `typelit.elm` |
| 94 | `typelit` | `intproc` | `negfloat` | `0\|-3.0\|` | — | — | `typelit.elm` |
| 95 | `typelit` | `intproc` | `negint` | `0\|-3\|` | — | — | `typelit.elm` |
| 96 | `monolit` | `intproc` | `main` | `0\|6765\|` | — | — | `monolit.elm` |
| 97 | `mxint` | `run` | `main` | `175` | — | — | `mxint.elm` |
| 98 | `mxstring` | `run` | `main` | `"2:Ann, Bo\|Hi Ann!"` | — | — | `mxstring.elm` |
| 99 | `iofile` | `run_io` | `main` | `"echo:hello\n"` | — | `hello.txt` | `iofile.elm` |
| 100 | `iofile` | `out_cmp` | — | — | — | — | — |
| 101 | `ioecho` | `run_io` | `main` | `hello\nworld\n2` | — | `echo.txt` | `ioecho.elm` |
| 102 | `readfile` | `run` | `main` | `runtime: cannot open file for read-file-as-string\n"hello=[hello\n] missing=[] empty=[] big=70000/tail-ok"` | — | — | `readfile.elm` |
| 103 | `taskpure` | `run` | `main` | `42` | — | — | `taskpure.elm` |
| 104 | `taskseq` | `run` | `main` | `6` | — | — | `taskseq.elm` |
| 105 | `taskattempt` | `run` | `main` | `"boom"` | — | — | `taskattempt.elm` |
| 106 | `execpipe` | `run` | `main` | `"0\|ho\|"` | — | — | `execpipe.elm` |
| 107 | `execenv` | `run` | `main` | `"hello\|1\|/tmp"` | — | — | `execenv.elm` |
| 108 | `execglob` | `run` | `main` | `"tests/elm-fixtures/globdir/?\|.\ntests/elm-fixtures/globdir/*\|.,..,x.txt\ntests/elm-fixtures/globdir/.*\|.,..\nexecbig.txt,execchain.txt,execenv.txt,execfallback.out.txt,execfallback.txt,execglob.txt,exechost.txt,execmal.txt,execnofile.txt,execpipe.txt,execsubchain.txt"` | — | — | `execglob.elm` |
| 109 | `asyncorder` | `run` | `main` | `"file,ran"` | — | — | `asyncorder.elm` |
| 110 | `fastexec` | `run` | `main` | `"0\|hi\n\|"` | — | — | `fastexec.elm` |
| 111 | `exechost` | `runhost` | `main` | `"3\|88894\|12345678910\|oops"` | — | — | `exechost.elm` |
| 112 | `execfallback` | `runhost` | `main` | `"ok"` | — | — | `execfallback.elm` |
| 113 | `execfallback` | `out_cmp` | — | — | — | — | — |
| 114 | `execmal` | `run` | `main` | `qbe-rt: qbe-rt: halt (a Mid prim reached its halt arm)` | — | — | `execmal.elm` |
| 115 | `execchain` | `run` | `main` | `"0\|start\nor-ran\nend\n\|"` | — | — | `execchain.elm` |
| 116 | `execsubchain` | `run` | `main` | `"0\|a\nb\n\|"` | — | — | `execsubchain.elm` |
| 117 | `execbig` | `run` | `main` | `"0\|168894\|0"` | — | — | `execbig.elm` |
| 118 | `execnofile` | `run` | `main` | `"1\|\|Input redirect file not found: no-such-file.txt\n"` | — | — | `execnofile.elm` |
| 119 | `asyncpure` | `run` | `main` | `"abc"` | — | — | `asyncpure.elm` |
| 120 | `signaldeath` | `sigdeath` | `main` | `"137\|\|"` | — | — | `signaldeath.elm` |
| 121 | `signaldeathasync` | `sigdeath` | `main` | `"137\|\|"` | — | — | `signaldeathasync.elm` |
| 122 | `dup` | `compile_error` | — | `duplicate top-level definition in Dup: f` | — | — | `dup.elm` |
| 123 | `shadowerr` | `compile_error` | — | `is both a top-level definition and imported via` | — | — | `shadowerr.elm` |
| 124 | `shadowtyperr` | `compile_error` | — | `is both a top-level definition and imported via` | — | — | `shadowtyperr.elm` |
| 125 | `ambimperr` | `compile_error` | — | `from two different modules` | — | — | `ambimperr.elm` |
| 126 | `cmporder` | `run` | `main` | `"LT GT EQ LT EQ LT GT EQ LT EQ LT EQ GT LT EQ LT LT EQ"` | — | — | `cmporder.elm` |
| 127 | `resultmaybe` | `run` | `main` | `"42 7 12 N 1 0 7 N 123 O42 E 9 5 O42 E E4 77 N O8 E 1 0 O6"` | — | — | `resultmaybe.elm` |
| 128 | `dictbasic` | `run` | `main` | `-1956` | — | — | `dictbasic.elm` |
| 129 | `setops` | `run` | `main` | `168` | — | — | `setops.elm` |
| 130 | `dictstress` | `run` | `main` | `1533354` | — | — | `dictstress.elm` |
| 131 | `bitwise` | `run` | `main` | `446` | — | — | `bitwise.elm` |
| 132 | `arraybasic` | `run` | `main` | `20799` | — | — | `arraybasic.elm` |
| 133 | `arraystress` | `run` | `main` | `7947531` | — | — | `arraystress.elm` |
| 134 | `vecfill` | `run` | `fill` | `499999500000` | `1000000` | — | `vecfill.elm` |
| 135 | `strunit` | `run` | `main` | `"111111111111111111111111111111111111111111111111111\|42.5\|2.0\|  一"` | — | — | `strunit.elm` |
| 136 | `p2pad` | `run` | `main` | `"11111111111111\|========================================\|    ab\|ab    "` | — | — | `p2pad.elm` |
| 137 | `nowunit` | `run` | `main` | `"now-ok order-ok"` | — | — | `nowunit.elm` |
| 138 | `progio` | `run_hostio` | `main` | `echo:01234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789\n"01234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789\|set\|pid-ok\|/tmp"` | — | `progio.txt` | `progio.elm` |
| 139 | `progio` | `out_cmp` | — | — | — | — | — |
| 140 | `readpipe` | `run_pipe` | `main` | `"pipe=[hello] big=70000"` | — | — | `readpipe.elm` |
| 141 | `dirunit` | `run` | `main` | `"alpha.txt,beta.txt,gamma/"` | — | — | `dirunit.elm` |
| 142 | `statunit` | `run` | `main` | `"s12-ok nd-ok reg-ok treg-ok mtime-ok s8-ok dir-ok nfile-ok tdir-ok miss-ok"` | — | — | `statunit.elm` |
| 143 | `statplus` | `run` | `main` | `"statplus-ok"` | — | — | `statplus.elm` |
| 144 | `rowpoly` | `run` | `main` | `34` | — | — | `rowpoly.elm` |
| 145 | `extrec` | `run` | `main` | `29` | — | — | `extrec.elm` |
| 146 | `insrec` | `run` | `main` | `105` | — | — | `insrec.elm` |
| 147 | `remrec` | `run` | `main` | `8` | — | — | `remrec.elm` |
| 148 | `rmprobe` | `run` | `main` | `6` | — | — | `rmprobe.elm` |
| 149 | `scopedup` | `run` | `main` | `17` | — | — | `scopedup.elm` |
| 150 | `recalias` | `run` | `main` | `33` | — | — | `recalias.elm` |
| 151 | `appendres` | `run` | `main` | `5` | — | — | `appendres.elm` |
| 152 | `tyerr_update_missing_field` | `compile_error` | — | `does not have field` | — | — | `tyerr_update_missing_field.elm` |
| 153 | `tyerr_ambiguous_append` | `compile_error` | — | `ambiguous` | — | — | `tyerr_ambiguous_append.elm` |
| 154 | `tyerr_numstr` | `compile_error` | — | `unify number with String` | — | — | `tyerr_numstr.elm` |
| 155 | `tyerr_arity` | `compile_error` | — | `apply non-function` | — | — | `tyerr_arity.elm` |
| 156 | `tyerr_remove_absent` | `compile_error` | — | `does not have field` | — | — | `tyerr_remove_absent.elm` |
| 157 | `rowgadt_select` | `compile_clean` | — | — | — | — | `rowgadt_select.elm` |
| 158 | `rowgadt_setx` | `compile_clean` | — | — | — | — | `rowgadt_setx.elm` |
| 159 | `rowgadt_absentfield` | `compile_error` | — | `is rigid` | — | — | `rowgadt_absentfield.elm` |
| 160 | `rowgadt_escape` | `compile_error` | — | `record does not have field l` | — | — | `rowgadt_escape.elm` |
| 161 | `rowgadt_eval` | `run` | `main` | `[cons 1 . true]` | — | — | `rowgadt_eval.elm` |
| 162 | `rowgadt_evalbad` | `compile_error` | — | `escaping row equation` | — | — | `rowgadt_evalbad.elm` |
| 163 | `rowgadt_het` | `run` | `main` | `"hi3"` | — | — | `rowgadt_het.elm` |
| 164 | `rowgadt_noescape` | `compile_error` | — | `is rigid` | — | — | `rowgadt_noescape.elm` |
| 165 | `rowgadt_l3i` | `run` | `main` | `"3"` | — | — | `rowgadt_l3i.elm` |
| 166 | `rowgadt_l3ii` | `compile_error` | — | `cannot unify {k:a\| b} with {\| a}` | — | — | `rowgadt_l3ii.elm` |
| 167 | `rowgadt_l3iii` | `run` | `main` | `1` | — | — | `rowgadt_l3iii.elm` |
| 168 | `rowgadt_hget` | `compile_clean` | — | — | — | — | `rowgadt_hget.elm` |
| 169 | `rowgadt_hget_bare` | `compile_clean` | — | — | — | — | `rowgadt_hget_bare.elm` |
| 170 | `rowgadt_hget_escape` | `compile_error` | — | `escaping row equation` | — | — | `rowgadt_hget_escape.elm` |
| 171 | `rowgadt_hget_badhead` | `compile_error` | — | `is rigid` | — | — | `rowgadt_hget_badhead.elm` |
| 172 | `rowgadt_escape_launder` | `compile_error` | — | `escaping row equation` | — | — | `rowgadt_escape_launder.elm` |
| 173 | `rowgadt_escape_wildcard` | `compile_error` | — | `escaping row equation` | — | — | `rowgadt_escape_wildcard.elm` |
| 174 | `rowgadt_ce1_prealias` | `compile_error` | — | `escaping row equation` | — | — | `rowgadt_ce1_prealias.elm` |
| 175 | `rowgadt_shape_rebuild` | `compile_clean` | — | — | — | — | `rowgadt_shape_rebuild.elm` |
| 176 | `rowgadt_dup_rebuild` | `compile_clean` | — | — | — | — | `rowgadt_dup_rebuild.elm` |
| 177 | `rowgadt_dup_fewer` | `compile_error` | — | `cannot unify a with {x:Int\|` | — | — | `rowgadt_dup_fewer.elm` |
| 178 | `rowgadt_fsm` | `run` | `main` | `"open:42"` | — | — | `rowgadt_fsm.elm` |
| 179 | `rowgadt_fsm_bad` | `compile_error` | — | `missing field closed` | — | — | `rowgadt_fsm_bad.elm` |
| 180 | `rowgadt_fsm_narrow` | `compile_error` | — | `cannot be unified with {broken:a\| b}` | — | — | `rowgadt_fsm_narrow.elm` |
| 181 | `rowgadt_fsm_nested` | `run` | `main` | `"open:42"` | — | — | `rowgadt_fsm_nested.elm` |
| 182 | `rowgadt_fsm_nested_bad` | `compile_error` | — | `cannot be unified with {broken:a\| b}` | — | — | `rowgadt_fsm_nested_bad.elm` |
| 183 | `aliasrow_readl` | `compile_error` | — | `is rigid (from the signature) and cannot be unified with {l:a\| b}` | — | — | `aliasrow_readl.elm` |
| 184 | `aliasrow_tailread` | `compile_error` | — | `is rigid (from the signature) and cannot be unified with {l:a\| b}` | — | — | `aliasrow_tailread.elm` |
| 185 | `aliasrow_boguswitness` | `compile_error` | — | `cannot determine label a from a row with no fields` | — | — | `aliasrow_boguswitness.elm` |
| 186 | `aliasrow_twocalls` | `compile_error` | — | `missing field l` | — | — | `aliasrow_twocalls.elm` |
| 187 | `aliasrow_plainread` | `compile_error` | — | `annotation is too general` | — | — | `aliasrow_plainread.elm` |
| 188 | `aliasrow_known` | `run` | `main` | `"7"` | — | — | `aliasrow_known.elm` |
| 189 | `aliasrow_fsm` | `run` | `main` | `"open:42\|open:42"` | — | — | `aliasrow_fsm.elm` |
| 190 | `aliasrow_witnessok` | `run` | `main` | `"1"` | — | — | `aliasrow_witnessok.elm` |
| 191 | `aliasrow_twook` | `run` | `main` | `"4"` | — | — | `aliasrow_twook.elm` |
| 192 | `aliasrow_inline_twin` | `compile_error` | — | `missing field l` | — | — | `aliasrow_inline_twin.elm` |
| 193 | `aliasrow_xmodule` | `compile_error2` | — | `cannot unify a with {\| a}` | — | — | `aliasrow_xmodule.elm` |
| 194 | `alias_poly_field_disconnect` | `compile_error` | — | `annotation is too general: the definition specializes a type variable the annotation promises to keep general` | — | — | `alias_poly_field_disconnect.elm` |
| 195 | `alias_swap_hang` | `run` | `main` | `"1s"` | — | — | `alias_swap_hang.elm` |
| 196 | `alias_inout_hang` | `run` | `main` | `"3"` | — | — | `alias_inout_hang.elm` |
| 197 | `alias_hk2_hang` | `run` | `main` | `"3"` | — | — | `alias_hk2_hang.elm` |
| 198 | `alias_row2` | `compile_error` | — | `cannot unify a with {\| a}` | — | — | `alias_row2.elm` |
| 199 | `rowgadt_lvar` | `run` | `main` | `"(1 + x)"` | — | — | `rowgadt_lvar.elm` |
| 200 | `rowgadt_lvar_refuse` | `compile_error` | — | `is rigid` | — | — | `rowgadt_lvar_refuse.elm` |
| 201 | `labelget` | `run` | `main` | `"7:hi"` | — | — | `labelget.elm` |
| 202 | `labelname` | `stagehook` | `main` | `"x"` | `LabelGen.emit labelgen_gen` | — | `labelname.elm` |
| 203 | `labelnarrow` | `run` | `main` | `"7:42"` | — | — | `labelnarrow.elm` |
| 204 | `labelrefuse` | `compile_error` | — | `is a label variable here` | — | — | `labelrefuse.elm` |
| 205 | `labeluser_type` | `run` | `main` | `"5"` | — | — | `labeluser_type.elm` |
| 206 | `labeluser_ctor` | `run` | `main` | `"x:y"` | — | — | `labeluser_ctor.elm` |
| 207 | `adtgaps` | `compile_error` | — | `non-exhaustive case` | — | — | `adtgaps.elm` |
| 208 | `refutneg` | `compile_error` | — | `non-exhaustive case` | — | — | `refutneg.elm` |
| 209 | `refutpos` | `run` | `main` | `5` | — | — | `refutpos.elm` |
| 210 | `refutbare` | `compile_error` | — | `non-exhaustive case` | — | — | `refutbare.elm` |
| 211 | `rowgadt_ce2_barevar` | `compile_error` | — | `cannot unify Int with String` | — | — | `rowgadt_ce2_barevar.elm` |
| 212 | `rowgadt_ce2_plain` | `compile_error` | — | `cannot unify RowgadtCe2Plain.Expr with String` | — | — | `rowgadt_ce2_plain.elm` |
| 213 | `rowgadt_ce3_fieldalias` | `compile_error` | — | `type variable a is rigid` | — | — | `rowgadt_ce3_fieldalias.elm` |
| 214 | `rowgadt_ce3a_tuple` | `compile_error` | — | `infinite type` | — | — | `rowgadt_ce3a_tuple.elm` |
| 215 | `rowgadt_ce3b_prealias` | `compile_error` | — | `infinite type` | — | — | `rowgadt_ce3b_prealias.elm` |
| 216 | `rowgadt_ce3c_let` | `compile_error` | — | `infinite type` | — | — | `rowgadt_ce3c_let.elm` |
| 217 | `liftself` | `run` | `main` | `515` | — | — | `liftself.elm` |
| 218 | `liftmutual` | `run` | `main` | `42` | — | — | `liftmutual.elm` |
| 219 | `liftfirstclass` | `run` | `main` | `100` | — | — | `liftfirstclass.elm` |
| 220 | `liftshadow` | `run` | `main` | `13` | — | — | `liftshadow.elm` |
| 221 | `liftfwd` | `run` | `main` | `6` | — | — | `liftfwd.elm` |
| 222 | `liftfwdmix` | `run` | `main` | `11` | — | — | `liftfwdmix.elm` |
| 223 | `liftnested` | `run` | `main` | `1002` | — | — | `liftnested.elm` |
| 224 | `liftnestedtuple` | `run` | `main` | `1003` | — | — | `liftnestedtuple.elm` |
| 225 | `liftnestedfinal` | `run` | `main` | `1002` | — | — | `liftnestedfinal.elm` |
| 226 | `liftnestedrec` | `run` | `main` | `100` | — | — | `liftnestedrec.elm` |
| 227 | `liftdelegate` | `run` | `main` | `5` | — | — | `liftdelegate.elm` |
| 228 | `liftdelegmut` | `run` | `main` | `0` | — | — | `liftdelegmut.elm` |
| 229 | `liftprelude` | `run` | `main` | `7` | — | — | `liftprelude.elm` |
| 230 | `liftenclosing` | `run` | `main` | `100` | — | — | `liftenclosing.elm` |
| 231 | `liftseqcap` | `run` | `main` | `2` | — | — | `liftseqcap.elm` |
| 232 | `liftfwdback` | `run` | `main` | `6` | — | — | `liftfwdback.elm` |
| 233 | `liftcapconfl` | `run` | `main` | `51` | — | — | `liftcapconfl.elm` |
| 234 | `liftcapconfl2` | `run` | `main` | `51` | — | — | `liftcapconfl2.elm` |
| 235 | `liftmodfwd` | `run` | `main` | `999` | — | — | `liftmodfwd.elm` |
| 236 | `liftpreludefwd` | `run` | `main` | `2` | — | — | `liftpreludefwd.elm` |
| 237 | `liftprelfwdfn` | `run` | `main` | `1000` | — | — | `liftprelfwdfn.elm` |
| 238 | `liftstaycall` | `run` | `main` | `702` | — | — | `liftstaycall.elm` |
| 239 | `liftdisjoint` | `run` | `main` | `35` | — | — | `liftdisjoint.elm` |
| 240 | `liftvaluecycle` | `compile_error` | — | `unknown name: v` | — | — | `liftvaluecycle.elm` |
| 241 | `liftrefuse` | `compile_error` | — | `unknown name: a` | — | — | `liftrefuse.elm` |
| 242 | `liftstayfwd` | `run` | `main` | `999` | — | — | `liftstayfwd.elm` |
| 243 | `liftcycshadows` | `run` | `main` | `0` | — | — | `liftcycshadows.elm` |
| 244 | `liftrelaxleak` | `run` | `main` | `999` | — | — | `liftrelaxleak.elm` |
| 245 | `liftdisjointshadow` | `run` | `main` | `3` | — | — | `liftdisjointshadow.elm` |
| 246 | `natcalloverflow` | `natdepth` | `main` | `500500` | `1000 20000 100000` | — | `natcalloverflow.elm` |
| 247 | `intcorner` | `intproc` | `wrapmul` | `0\|0\|` | `1` | — | `intcorner.elm` |
| 248 | `intcorner` | `intproc` | `truncdiv` | `0\|-3\|` | `7` | — | `intcorner.elm` |
| 249 | `intcorner` | `intproc` | `divzero` | `1\|\|qbe-rt: division by zero: `// 0` has no i64 value` | `0` | — | `intcorner.elm` |
| 250 | `intcorner` | `intproc` | `minbyneg` | `1\|\|qbe-rt: division overflow: `INT64_MIN // -1` is 2^63, which is not an i64` | `1` | — | `intcorner.elm` |
| 251 | `intbig` | `intproc` | `maxi64` | `0\|9223372036854775807\|` | — | — | `intbig.elm` |
| 252 | `intbig` | `intproc` | `mini64` | `0\|-9223372036854775808\|` | — | — | `intbig.elm` |
| 253 | `intbig` | `intproc` | `above53` | `0\|9007199254740993\|` | — | — | `intbig.elm` |
| 254 | `intbig` | `intproc` | `bigmul` | `0\|1152921504606846975\|` | — | — | `intbig.elm` |
| 255 | `intbig` | `intproc` | `bigdiff` | `0\|1152921504606846976\|` | — | — | `intbig.elm` |
| 256 | `intbig` | `intproc` | `hexmax` | `0\|9223372036854775807\|` | — | — | `intbig.elm` |
| 257 | `intbig` | `intproc` | `patmatch` | `0\|1\|` | `9223372036854775807` | — | `intbig.elm` |
| 258 | `intbig` | `intproc` | `patmatch` | `0\|0\|` | `5` | — | `intbig.elm` |
| 259 | `inttoobigparse` | `intreject` | — | `parse error at row 16 column 5: integer literal `99999999999999999999` is out of range: this language's Int is a signed 64-bit integer` | — | — | `inttoobigparse.elm` |
| 260 | `inttoobig` | `intreject` | — | `integer literal `9223372036854775808` is out of range: it is the magnitude of INT64_MIN` | — | — | `inttoobig.elm` |
| 261 | `inttoobighex` | `intreject` | — | `integer literal `9223372036854775808` is out of range: it is the magnitude of INT64_MIN` | — | — | `inttoobighex.elm` |
| 262 | `boxfloat` | `intproc` | `boxadd` | `0\|1152921504606847000.0\|` | — | — | `boxfloat.elm` |
| 263 | `boxfloat` | `intproc` | `boxaddrev` | `0\|1152921504606847000.0\|` | — | — | `boxfloat.elm` |
| 264 | `boxfloat` | `intproc` | `boxbigsum` | `0\|11152921504606847000.0\|` | — | — | `boxfloat.elm` |
| 265 | `boxfloat` | `intproc` | `boxaddint` | `0\|2305843009213693953\|` | — | — | `boxfloat.elm` |
| 266 | `boxfloat` | `intproc` | `boxnegint` | `0\|-2305843009213693952\|` | — | — | `boxfloat.elm` |
| 267 | `boxfloat` | `intproc` | `boxnegbox` | `0\|-2305843009213693954\|` | — | — | `boxfloat.elm` |
| 268 | `cmpfast` | `intproc` | `ltfix` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 269 | `cmpfast` | `intproc` | `lefix` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 270 | `cmpfast` | `intproc` | `gtfix` | `0\|0\|` | `1` | — | `cmpfast.elm` |
| 271 | `cmpfast` | `intproc` | `gefix` | `0\|0\|` | `1` | — | `cmpfast.elm` |
| 272 | `cmpfast` | `intproc` | `boolgt` | `0\|false\|` | `1` | — | `cmpfast.elm` |
| 273 | `cmpfast` | `intproc` | `ltfloat` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 274 | `cmpfast` | `intproc` | `boxedlt` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 275 | `cmpfast` | `intproc` | `boxfix` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 276 | `cmpfast` | `intproc` | `nanlt` | `0\|0\|` | `1` | — | `cmpfast.elm` |
| 277 | `cmpfast` | `intproc` | `nanle` | `0\|0\|` | `1` | — | `cmpfast.elm` |
| 278 | `cmpfast` | `intproc` | `inflt` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 279 | `cmpfast` | `intproc` | `infge` | `0\|1\|` | `1` | — | `cmpfast.elm` |
| 280 | `s4w` | `intproc` | `main` | `0\|11111110110101\|` | `3` | — | `s4w.elm` |
| 281 | `s4w` | `intproc` | `bigLt` | `0\|true\|` | `1152921504606846976` | — | `s4w.elm` |
| 282 | `s4w` | `intproc` | `bigEq` | `0\|true\|` | `1152921504606846976` | — | `s4w.elm` |
| 283 | `s4w` | `intproc` | `bigEq2` | `0\|true\|` | `1152921504606846976 1152921504606846976` | — | `s4w.elm` |
| 284 | `s4w` | `intproc` | `bigGe` | `0\|true\|` | `1152921504606846976` | — | `s4w.elm` |
| 285 | `s4w` | `intproc` | `negBig` | `0\|true\|` | `-1152921504606846977` | — | `s4w.elm` |
| 286 | `s4w` | `intproc` | `wrapCmp` | `0\|false\|` | `9223372036854775807` | — | `s4w.elm` |
| 287 | `s4w` | `intproc` | `regDiv` | `0\|-3\|` | `0` | — | `s4w.elm` |
| 288 | `s4w` | `intproc` | `regMod` | `0\|1\|` | `0` | — | `s4w.elm` |
| 289 | `s4w` | `intproc` | `regNegDiv` | `0\|-3\|` | `0` | — | `s4w.elm` |
| 290 | `s4w` | `intproc` | `addp` | `0\|8\|` | `3 5` | — | `s4w.elm` |
| 291 | `s4w` | `intproc` | `addp` | `0\|-1\|` | `-4 3` | — | `s4w.elm` |
| 292 | `s4w` | `intproc` | `subp` | `0\|-2\|` | `3 5` | — | `s4w.elm` |
| 293 | `s4w` | `intproc` | `subp` | `0\|-1\|` | `-4 -3` | — | `s4w.elm` |
| 294 | `s4w` | `intproc` | `mulp` | `0\|42\|` | `6 7` | — | `s4w.elm` |
| 295 | `s4w` | `intproc` | `mulp` | `0\|-12\|` | `-3 4` | — | `s4w.elm` |
| 296 | `s4w` | `intproc` | `chain3` | `0\|6\|` | `1 2 3` | — | `s4w.elm` |
| 297 | `s4w` | `intproc` | `mixed` | `0\|15\|` | `2 3 4 1` | — | `s4w.elm` |
| 298 | `s4w` | `intproc` | `letTwice` | `0\|14\|` | `3 4` | — | `s4w.elm` |
| 299 | `s4w` | `intproc` | `letCall` | `0\|21\|` | `3 4` | — | `s4w.elm` |
| 300 | `s4w` | `intproc` | `letList` | `0\|14\|` | `3 4` | — | `s4w.elm` |
| 301 | `s4w` | `intproc` | `letCapture` | `0\|7\|` | `3 4` | — | `s4w.elm` |
| 302 | `s4w` | `intproc` | `letCase` | `0\|10\|` | `1 0` | — | `s4w.elm` |
| 303 | `s4w` | `intproc` | `letCase` | `0\|20\|` | `2 0` | — | `s4w.elm` |
| 304 | `s4w` | `intproc` | `appArm` | `0\|14\|` | `3 4` | — | `s4w.elm` |
| 305 | `s4w` | `intproc` | `appCtl` | `0\|7\|` | `3 4` | — | `s4w.elm` |
| 306 | `s4w` | `intproc` | `ovAdd` | `0\|1152921504606846976\|` | `1152921504606846975` | — | `s4w.elm` |
| 307 | `s4w` | `intproc` | `ovMul` | `0\|4611686018427387900\|` | `1152921504606846975` | — | `s4w.elm` |
| 308 | `s4w` | `intproc` | `ovSub` | `0\|-1152921504606846977\|` | `-1152921504606846976` | — | `s4w.elm` |
| 309 | `s4w` | `intproc` | `ovMax` | `0\|-9223372036854775808\|` | `9223372036854775807` | — | `s4w.elm` |
| 310 | `s4w` | `intproc` | `ovCell` | `0\|1152921504606846975\|` | `1152921504606846976` | — | `s4w.elm` |
| 311 | `s4w` | `intproc` | `ovRound` | `0\|1152921504606846975\|` | `1152921504606846975` | — | `s4w.elm` |
| 312 | `s4w` | `intproc` | `wrapAddCmp` | `0\|true\|` | `9223372036854775807` | — | `s4w.elm` |
| 313 | `intpow` | `intproc` | `powsmall` | `0\|1024\|` | — | — | `intpow.elm` |
| 314 | `intpow` | `intproc` | `powzero` | `0\|1\|` | — | — | `intpow.elm` |
| 315 | `intpow` | `intproc` | `powwrap` | `0\|0\|` | — | — | `intpow.elm` |
| 316 | `intpow` | `intproc` | `powbig` | `0\|4052555153018976267\|` | — | — | `intpow.elm` |
| 317 | `intpow` | `intproc` | `powneg` | `1\|\|qbe-rt: negative exponent: `^` requires an exponent >= 0` | `1` | — | `intpow.elm` |
| 318 | `floatkernel` | `intproc` | `sqrtt` | `0\|1.5\|` | — | — | `floatkernel.elm` |
| 319 | `floatkernel` | `intproc` | `sqrttwo` | `0\|1.4142135623730951\|` | — | — | `floatkernel.elm` |
| 320 | `floatkernel` | `intproc` | `logbasetwo` | `0\|10.0\|` | — | — | `floatkernel.elm` |
| 321 | `floatkernel` | `intproc` | `logbasten` | `0\|2.9999999999999996\|` | — | — | `floatkernel.elm` |
| 322 | `floatkernel` | `intproc` | `logbasee` | `0\|1.6094379124341003\|` | — | — | `floatkernel.elm` |
| 323 | `floatkernel` | `intproc` | `sint` | `0\|0.8414709848078965\|` | — | — | `floatkernel.elm` |
| 324 | `floatkernel` | `intproc` | `cost` | `0\|0.5403023058681398\|` | — | — | `floatkernel.elm` |
| 325 | `floatkernel` | `intproc` | `tant` | `0\|1.5574077246549023\|` | — | — | `floatkernel.elm` |
| 326 | `floatkernel` | `intproc` | `asint` | `0\|0.5235987755982989\|` | — | — | `floatkernel.elm` |
| 327 | `floatkernel` | `intproc` | `acost` | `0\|1.0471975511965979\|` | — | — | `floatkernel.elm` |
| 328 | `floatkernel` | `intproc` | `atant` | `0\|0.7853981633974483\|` | — | — | `floatkernel.elm` |
| 329 | `floatkernel` | `intproc` | `atan2t` | `0\|0.4636476090008061\|` | — | — | `floatkernel.elm` |
| 330 | `floatkernel` | `intproc` | `et` | `0\|2.718281828459045\|` | — | — | `floatkernel.elm` |
| 331 | `floatkernel` | `intproc` | `pit` | `0\|3.141592653589793\|` | — | — | `floatkernel.elm` |
| 332 | `floatkernel` | `intproc` | `degreet` | `0\|3.141592653589793\|` | — | — | `floatkernel.elm` |
| 333 | `floatkernel` | `intproc` | `degreet60` | `0\|1.0471975511965976\|` | — | — | `floatkernel.elm` |
| 334 | `floatkernel` | `intproc` | `radianst` | `0\|1.0\|` | — | — | `floatkernel.elm` |
| 335 | `floatkernel` | `intproc` | `turnst` | `0\|3.141592653589793\|` | — | — | `floatkernel.elm` |
| 336 | `floatkernel` | `intproc` | `roundt` | `0\|3\|` | — | — | `floatkernel.elm` |
| 337 | `floatkernel` | `intproc` | `roundneg` | `0\|-2\|` | — | — | `floatkernel.elm` |
| 338 | `floatkernel` | `intproc` | `roundez` | `0\|0\|` | — | — | `floatkernel.elm` |
| 339 | `floatkernel` | `intproc` | `roundhalf` | `0\|0\|` | — | — | `floatkernel.elm` |
| 340 | `floatkernel` | `intproc` | `floort` | `0\|2\|` | — | — | `floatkernel.elm` |
| 341 | `floatkernel` | `intproc` | `floorneg` | `0\|-3\|` | — | — | `floatkernel.elm` |
| 342 | `floatkernel` | `intproc` | `ceilt` | `0\|3\|` | — | — | `floatkernel.elm` |
| 343 | `floatkernel` | `intproc` | `ceilneg` | `0\|-2\|` | — | — | `floatkernel.elm` |
| 344 | `floatkernel` | `intproc` | `trunct` | `0\|2\|` | — | — | `floatkernel.elm` |
| 345 | `floatkernel` | `intproc` | `truncneg` | `0\|-2\|` | — | — | `floatkernel.elm` |
| 346 | `floatkernel` | `intproc` | `isnansq` | `0\|1\|` | — | — | `floatkernel.elm` |
| 347 | `floatkernel` | `intproc` | `isnanplain` | `0\|0\|` | — | — | `floatkernel.elm` |
| 348 | `floatkernel` | `intproc` | `isnannull` | `0\|1\|` | — | — | `floatkernel.elm` |
| 349 | `floatkernel` | `intproc` | `isinft` | `0\|1\|` | — | — | `floatkernel.elm` |
| 350 | `floatkernel` | `intproc` | `isinfplain` | `0\|0\|` | — | — | `floatkernel.elm` |
| 351 | `floatkernel` | `intproc` | `roundnan` | `1\|\|qbe-rt: round: NaN or Infinity has no Int value` | — | — | `floatkernel.elm` |
| 352 | `floatkernel` | `intproc` | `floorinf` | `1\|\|qbe-rt: floor: NaN or Infinity has no Int value` | — | — | `floatkernel.elm` |
| 353 | `floatkernel` | `intproc` | `ceilinf` | `1\|\|qbe-rt: ceiling: NaN or Infinity has no Int value` | — | — | `floatkernel.elm` |
| 354 | `floatkernel` | `intproc` | `truncinf` | `1\|\|qbe-rt: truncate: NaN or Infinity has no Int value` | — | — | `floatkernel.elm` |
| 355 | `floatkernel` | `intproc` | `truncbig` | `0\|3000000000\|` | — | — | `floatkernel.elm` |
| 356 | `floatkernel` | `intproc` | `truncbigneg` | `0\|-3000000000\|` | — | — | `floatkernel.elm` |
| 357 | `floatkernel` | `intproc` | `roundbig` | `0\|3000000001\|` | — | — | `floatkernel.elm` |
| 358 | `floatkernel` | `intproc` | `roundpastlog` | `0\|2147483649\|` | — | — | `floatkernel.elm` |
| 359 | `floatkernel` | `intproc` | `floorbig` | `0\|4294967296\|` | — | — | `floatkernel.elm` |
| 360 | `floatkernel` | `intproc` | `ceilbigneg` | `0\|-2147483649\|` | — | — | `floatkernel.elm` |
| 361 | `floatkernel` | `intproc` | `roundbigneg` | `0\|-2147483649\|` | — | — | `floatkernel.elm` |
| 362 | `floatkernel` | `intproc` | `trunc2p53` | `0\|9007199254740992\|` | — | — | `floatkernel.elm` |
| 363 | `floatkernel` | `intproc` | `floor2p53neg` | `0\|-9007199254740992\|` | — | — | `floatkernel.elm` |
| 364 | `letstar` | `letrow` | `main` | `42` | — | — | `letstar.elm` |
| 365 | `letstar` | `letrow` | `andplus` | `42` | — | — | `letstar.elm` |
| 366 | `letstar` | `letrow` | `shortcircuit` | `-1` | — | — | `letstar.elm` |
| 367 | `letstar_res` | `letrow` | `main` | `42` | — | — | `letstar_res.elm` |
| 368 | `letstar_res` | `letrow` | `andplus` | `42` | — | — | `letstar_res.elm` |
| 369 | `letstar_res` | `letrow` | `shortcircuit` | `-1` | — | — | `letstar_res.elm` |
| 370 | `letstar_nobind` | `intreject` | — | `type error at 11:5: unknown name: andThen` | — | — | `letstar_nobind.elm` |
| 371 | `letstar_mixed` | `intreject` | — | `cannot unify Prelude.Maybe number with Prelude.Result` | — | — | `letstar_mixed.elm` |
| 372 | `letstar_ambig` | `intreject` | — | `is imported via `exposing` from two different modules: Maybe and Result` | — | — | `letstar_ambig.elm` |
| 373 | `letstar_three` | `intreject` | — | ``let+` takes exactly two bindings` | — | — | `letstar_three.elm` |
| 374 | `stageemit` | `stagerow` | `main` | `"hello, world!"` | — | — | `stageemit.elm` |
| 375 | `stagegen` | `stagerow` | `main` | `"module StageEmit exposing (main)\n\nmain : String\nmain = "hello, world!"\n"` | — | — | `stagegen.elm` |
| 376 | `stagewords` | `stagerow` | `main` | `"dot.sep 2 and bob"` | — | — | `stagewords.elm` |
| 377 | `stagewords` | `stagerow` | `blank` | `""` | — | — | `stagewords.elm` |
| 378 | `stageemit` | `stagesame` | — | `stagegen.module` | — | — | `stageemit.elm` |
| 379 | `stagenoq` | `intreject` | — | `a splice `.~e.` is only valid inside a quote` | — | — | `stagenoq.elm` |
| 380 | `stageopen` | `intreject` | — | `unterminated quote: the template must be closed with `>.`` | — | — | `stageopen.elm` |
| 381 | `stagensp` | `stagereject` | — | `cannot unify number with Staging.Code` | — | — | `stagensp.elm` |
| 382 | `stagenostr` | `stagereject` | — | `cannot unify Staging.Code with String` | — | — | `stagenostr.elm` |
| 383 | `stageconcat` | `stagereject` | — | `cannot unify appendable with Staging.Code` | — | — | `stageconcat.elm` |
| 384 | `typedquote_clean` | `stagerow` | `main` | `"40 + 2"` | — | — | `typedquote_clean.elm` |
| 385 | `typedquote_mini` | `stagerow` | `main` | `"(n) + ((n) + (n))"` | — | — | `typedquote_mini.elm` |
| 386 | `typedquote_residual` | `stagerow` | `main` | `"(1) + ((2) + (3))"` | — | — | `typedquote_residual.elm` |
| 387 | `typedquote_escape` | `stagereject` | — | `CodeResult tier_R` | — | — | `typedquote_escape.elm` |
| 388 | `typedquote_badbody` | `stagereject` | — | `cannot unify number with String` | — | — | `typedquote_badbody.elm` |
| 389 | `typedquote_badsplice` | `stagereject` | — | `cannot unify number with Code` | — | — | `typedquote_badsplice.elm` |
| 390 | `typedquote_notstring` | `stagereject` | — | `cannot unify Code {} Int with String` | — | — | `typedquote_notstring.elm` |
| 391 | `typedquote_binder_unchecked` | `stagereject` | — | `cannot unify a -> number with Int` | — | — | `typedquote_binder_unchecked.elm` |
| 392 | `typedquote_openrender` | `stagereject` | — | `open code cannot be rendered: bind x first` | — | — | `typedquote_openrender.elm` |
| 393 | `typedquote_labelref_rigid` | `stagereject` | — | `a label reference needs its label in the code` | — | — | `typedquote_labelref_rigid.elm` |
| 394 | `typedquote_binder_wronglabel` | `stagereject` | — | `a label binder must name a label the code` | — | — | `typedquote_binder_wronglabel.elm` |
| 395 | `typedquote_binder_dup` | `stagereject` | — | `a label binder must name a label the code` | — | — | `typedquote_binder_dup.elm` |
| 396 | `typedquote_binder_open` | `stagereject` | — | `open code cannot be rendered: bind y first` | — | — | `typedquote_binder_open.elm` |
| 397 | `typedquote_binder_escape` | `stagereject` | — | `escaping row equation` | — | — | `typedquote_binder_escape.elm` |
| 398 | `typedquote_binder_branch` | `stagereject` | — | `escaping row equation` | — | — | `typedquote_binder_branch.elm` |
| 399 | `typedquote_binder_badname` | `stagereject` | — | `a label binder` | — | — | `typedquote_binder_badname.elm` |
| 400 | `typedquote_binder_ok` | `stagerow` | `main` | `"(\\x -> x + 1)"` | — | — | `typedquote_binder_ok.elm` |
| 401 | `typedquote_ref_merge` | `stagerow` | `main` | `"(\\x -> (\\y -> x + y))"` | — | — | `typedquote_ref_merge.elm` |
| 402 | `typedquote_binder_alias` | `stagerow` | `main` | `"(\\q -> q)"` | — | — | `typedquote_binder_alias.elm` |
| 403 | `flexlit_quote` | `stagerow` | `main` | `"1"` | — | — | `flexlit_quote.elm` |
| 404 | `flexlit_flagship` | `stagerow` | `main` | `"1"` | — | — | `flexlit_flagship.elm` |
| 405 | `flexlit_int` | `flexlit_int` | `main` | `1` | — | — | `flexlit_int.elm` |
| 406 | `flexlit_float` | `flexlit_float` | `main` | `1.5` | — | — | `flexlit_float.elm` |
| 407 | `flexlit_string` | `elmerr` | — | `cannot unify number with a` | — | — | `flexlit_string.elm` |
| 408 | `flexlit_boolnum` | `elmerr` | — | `cannot unify number with a` | — | — | `flexlit_boolnum.elm` |
| 409 | `d3row` | `d3row` | `main` | `15` | — | — | `d3row.elm` |
| 410 | `labelenvget` | `labelenvget` | `main` | `"52"` | — | — | `labelenvget.elm` |
| 411 | `labelenv_noeq` | `intreject` | — | `is rigid (from the signature) and cannot be unified with {a:b\| c}` | — | — | `labelenv_noeq.elm` |
| 412 | `labelenv_absorb` | `intreject` | — | `cannot be unified with {a:Int\| b}` | — | — | `labelenv_absorb.elm` |
| 413 | `labelenv_leak` | `intreject` | — | `cannot be unified with {a:Int\| b}` | — | — | `labelenv_leak.elm` |
| 414 | `labelenv_wildcard` | `intreject` | — | `cannot be unified with {a:Int\| b}` | — | — | `labelenv_wildcard.elm` |
| 415 | `labelenv_twolabels` | `intreject` | — | `cannot be unified with {a:Int\| b}` | — | — | `labelenv_twolabels.elm` |
| 416 | `labelenv_krow` | `intreject` | — | `cannot be unified with {y:Int\| a}` | — | — | `labelenv_krow.elm` |
| 417 | `labelenv_quote` | `stagereject` | — | `CodeResult tier_R` | — | — | `labelenv_quote.elm` |
| 418 | `rank2_id` | `rank2_id` | `main` | `"1\|x"` | — | — | `rank2_id.elm` |
| 419 | `rank2_spec` | `rank2_spec` | `main` | `"1\|x"` | — | — | `rank2_spec.elm` |
| 420 | `rank2_nested` | `rank2_nested` | `main` | `2` | — | — | `rank2_nested.elm` |
| 421 | `rank2_rigid_neg` | `elmerr` | — | `cannot unify number with a` | — | — | `rank2_rigid_neg.elm` |
| 422 | `rank2_branch_neg` | `elmerr` | — | `is rigid (from the signature) and cannot be unified with {x:a\| b}` | — | — | `rank2_branch_neg.elm` |
| 423 | `rank2_escape_neg` | `elmerr` | — | `the polymorphic argument's type variable escapes its argument` | — | — | `rank2_escape_neg.elm` |
| 424 | `rank2_posrefuse` | `rank2_posrefuse` | `main` | `"2\|x"` | — | — | `rank2_posrefuse.elm` |
| 425 | `rank2_shadow` | `elmerr` | — | `a nested `type` binder may not reuse a name that is used elsewhere in the same annotation (no shadowing)` | — | — | `rank2_shadow.elm` |
| 426 | `rank2_alpha` | `rank2_alpha` | `main` | `1` | — | — | `rank2_alpha.elm` |
| 427 | `rank2_aliasfield` | `rank2_aliasfield` | `main` | `41` | — | — | `rank2_aliasfield.elm` |
| 428 | `a2b_tuplepos` | `elmerr` | — | `a `type` binder is allowed only in a function's argument or result position, a record field, or a let annotation` | — | — | `a2b_tuplepos.elm` |
| 429 | `a2b_ctorarg` | `elmerr` | — | `a `type` binder is allowed only in a function's argument or result position, a record field, or a let annotation` | — | — | `a2b_ctorarg.elm` |
| 430 | `a2b_ctorresult` | `elmerr` | — | `a `type` binder is allowed only in a function's argument or result position, a record field, or a let annotation` | — | — | `a2b_ctorresult.elm` |
| 431 | `a2b_aliastop` | `elmerr` | — | `a `type` binder is allowed only in a function's argument or result position, a record field, or a let annotation` | — | — | `a2b_aliastop.elm` |
| 432 | `a2b_letsig` | `elmerr` | — | `a `type` binder is allowed only in a function's argument or result position, a record field, or a let annotation` | — | — | `a2b_letsig.elm` |
| 433 | `a2b_letsig_ok` | `a2b_letsig_ok` | `main` | `3` | — | — | `a2b_letsig_ok.elm` |
| 434 | `a2b_fieldpos` | `a2b_fieldpos` | `main` | `"1\|x"` | — | — | `a2b_fieldpos.elm` |
| 435 | `a2b_fieldalias` | `a2b_fieldalias` | `main` | `"1\|x"` | — | — | `a2b_fieldalias.elm` |
| 436 | `a2b_fieldarg` | `a2b_fieldarg` | `main` | `"1\|x"` | — | — | `a2b_fieldarg.elm` |
| 437 | `a2b_resrec` | `a2b_resrec` | `main` | `"2\|x"` | — | — | `a2b_resrec.elm` |
| 438 | `a2b_fieldupdate` | `a2b_fieldupdate` | `main` | `"1\|x"` | — | — | `a2b_fieldupdate.elm` |
| 439 | `a2b_resarrow` | `a2b_resarrow` | `main` | `"7\|x"` | — | — | `a2b_resarrow.elm` |
| 440 | `a2b_fieldrigid` | `elmerr` | — | `cannot unify number with a` | — | — | `a2b_fieldrigid.elm` |
| 441 | `a2b_fieldshape` | `elmerr` | — | `missing field h` | — | — | `a2b_fieldshape.elm` |
| 442 | `a2b_fieldescape` | `elmerr` | — | `the polymorphic binder's type variable escapes its position` | — | — | `a2b_fieldescape.elm` |
| 443 | `a2b_resescape` | `elmerr` | — | `the polymorphic binder's type variable escapes its position` | — | — | `a2b_resescape.elm` |
| 444 | `a2b_holepoly` | `elmerr` | — | `cannot be closed over a shape containing a rigid type variable` | — | — | `a2b_holepoly.elm` |
| 445 | `a2b_polyunify` | `elmerr` | — | `a polymorphic type may not be unified` | — | — | `a2b_polyunify.elm` |
| 446 | `a2b_letpos` | `a2b_letpos` | `main` | `"1\|x"` | — | — | `a2b_letpos.elm` |
| 447 | `a2b_tuplefield` | `a2b_tuplefield` | `main` | `"1\|x"` | — | — | `a2b_tuplefield.elm` |
| 448 | `a2b_fieldpat` | `a2b_fieldpat` | `main` | `"1\|x"` | — | — | `a2b_fieldpat.elm` |
| 449 | `a2b_letgen` | `elmerr` | — | `a binding may not be let-generalized to a polytype` | — | — | `a2b_letgen.elm` |
| 450 | `a2b_letescape` | `elmerr` | — | `the polymorphic binder's type variable escapes its position` | — | — | `a2b_letescape.elm` |
| 451 | `a2b_tupleescape` | `elmerr` | — | `the polymorphic binder's type variable escapes its position` | — | — | `a2b_tupleescape.elm` |
| 452 | `a2b_letfieldval` | `elmerr` | — | `a polymorphic type may not be unified` | — | — | `a2b_letfieldval.elm` |
| 453 | `a2b_letgen_free` | `elmerr` | — | `annotation is too general` | — | — | `a2b_letgen_free.elm` |
| 454 | `a2b_modrec` | `a2b_modrec` | `main` | `"3\|x!!\|3\|y"` | — | — | `Records.elm` |
| 455 | `a2b_modrec_rigid` | `elmerr` | — | `cannot unify number with a` | — | — | `RefuseRigid.elm` |
| 456 | `a2b_modrec_alias` | `elmerr` | — | `a `type` binder is allowed only in a function's argument or result position, a record field, or a let annotation` | — | — | `RefuseAlias.elm` |
| 457 | `a3f_pkg_named` | `a3f_pkg_named` | `main` | `"3\|x!!"` | — | — | `a3f_pkg_named.elm` |
| 458 | `a3f_pkg_inline` | `a3f_pkg_inline` | `main` | `"3\|x!!"` | — | — | `a3f_pkg_inline.elm` |
| 459 | `a3f_pkg_result` | `a3f_pkg_result` | `main` | `"3\|x!!"` | — | — | `a3f_pkg_result.elm` |
| 460 | `a3f_pkg_hof` | `a3f_pkg_hof` | `main` | `"3"` | — | — | `a3f_pkg_hof.elm` |
| 461 | `a3f_pkg_direct` | `a3f_pkg_direct` | `main` | `"3\|x!!"` | — | — | `a3f_pkg_direct.elm` |
| 462 | `a3f_pkg_escape` | `elmerr` | — | `type variable a is rigid (from the signature) and cannot be unified with a -> a` | — | — | `a3f_pkg_escape.elm` |
| 463 | `a3f_pkg_rigid` | `elmerr` | — | `cannot unify number with a` | — | — | `a3f_pkg_rigid.elm` |
| 464 | `a3f_pkg_shape` | `elmerr` | — | `missing field extra` | — | — | `a3f_pkg_shape.elm` |
| 465 | `a3f_upd_inline` | `a3f_upd_inline` | `main` | `"3\|x!!"` | — | — | `a3f_upd_inline.elm` |
| 466 | `a3f_upd_rigid` | `elmerr` | — | `cannot unify number with a` | — | — | `a3f_upd_rigid.elm` |
| 467 | `a3f_example` | `a3f_example` | `main` | `"3\|x!!\|3\|y/3\|x!!\|3\|y/3\|x!!\|3\|y#3\|x!!\|3\|y"` | — | — | `Functors.elm` |
| 468 | `rank2_handler` | `rank2_handler` | `main` | `"/sum=(1 + 2)=>3;/greet=(<hi> ++ <!>)=>hi!;"` | — | — | `Handler.elm` |
| 469 | `rank2_flagship` | `rank2_flagship` | `main` | `"(1 + 2)\|(if (1 < 2) then 10 else 20)\|((1 + 2) < 4)\|(\\x -> (x + 3))"` | — | — | `StagedRank2.elm` |
| 470 | `rank2_openbinder_neg` | `elmerr` | — | `open code cannot be rendered: bind x first` | — | — | `rank2_openbinder_neg.elm` |
| 471 | `rank2_render_name` | `rank2_render_name` | `main` | `"2;1;0\|<hi>"` | — | — | `rank2_render_name.elm` |
| 472 | `letgen_rigid_launder` | `intreject` | — | `cannot unify number with a` | — | — | `letgen_rigid_launder.elm` |
| 473 | `letgen_alias_launder` | `intreject` | — | `cannot unify Int with String` | — | — | `letgen_alias_launder.elm` |
| 474 | `stagehook_main` | `stagehook` | `main` | `"20:30:0"` | `StageHookGen.emit stagehook_gen` | — | `stagehook_main.elm` |
| 475 | `stagehook_main` | `stagehooktwin` | `main` | `"20:30:0"` | — | — | `stagehook_main.elm` |
| 476 | `stagehook_main` | `stagetext` | `main` | `stagehookspec` | `StageHookGen.emit stagehook_gen` | — | `stagehook_main.elm` |
| 477 | `stagehook_main` | `stagedet` | `main` | `stagehookspec` | `StageHookGen.emit stagehook_gen` | — | `stagehook_main.elm` |
| 478 | `stagehook_bad` | `stagerefuse` | — | `type error at 4:1: cannot unify String with Int` | — | — | `stagehook_bad.elm` |
| 479 | `stagehook_nomod` | `stagerefuse` | — | `declares no `module <Name>` header` | — | — | `stagehook_nomod.elm` |
| 480 | `m1_stage` | `stagetypes` | `main` | `m1_stage` | `StageHookGen.emit stagehook_gen` | — | `m1_stage.elm` |
| 481 | `stagedinterp_main` | `stagedinterp` | `main` | `"3:10:7:104:9:true:512256000"` | — | — | `StagedMain.elm` |
| 482 | `stagedinterp_main` | `stagedinterptwin` | `main` | `"3:10:7:104:9:true:512256000"` | — | — | `StagedTwin.elm` |
| 483 | `stagedinterp_main` | `stagedinterpdet` | `main` | `StagedEmit` | — | — | `StagedMain.elm` |
| 484 | `stagedinterp_main` | `stageinterptext` | `main` | `StagedEmit` | `StagedEmit stagedinterp.module` | — | `StagedMain.elm` |
| 485 | `stagedtyped_main` | `stagedtyped` | `main` | `"3:10:7:104:9:true:512256000"` | — | — | `StagedTypedMain.elm` |
| 486 | `stagedtyped_main` | `stagedtypedtext` | `main` | `StagedTypedEmit` | `text StagedTypedEmit stagedtyped.module` | — | `StagedTypedMain.elm` |
| 487 | `stagedtyped_main` | `stagedtypeddet` | `main` | `StagedTypedEmit` | `det StagedTypedEmit` | — | `StagedTypedMain.elm` |
| 488 | `stagedtyped_oracle` | `stagedtypedoracle` | `main` | `"p1=ok:p2=ok:pb=ok:p3=ok:p4=ok:p5=ok:bench=ok"` | — | — | `StagedTypedOracle.elm` |
| 489 | `stagedtyped_open` | `stagedtypedopen` | — | `code cannot be rendered: bind x first` | `open code cannot be rendered: bind x first` | — | `StagedTypedMain.elm` |
| 490 | `links_main` | `linkstab` | `main` | `"/user/42\|user=/user/42=>42;search=/search/q/cat=>cat;"` | — | — | `LinksMain.elm` |
| 491 | `links_emit_text` | `linkstab` | `main` | `main` | `text LinksEmit links_emit.module` | — | `LinksMain.elm` |
| 492 | `links_det` | `linkstab` | `main` | `main` | `det LinksEmit` | — | `LinksMain.elm` |
| 493 | `links_oracle` | `linkstab` | `main` | `"user=ok:search=ok:link=ok"` | — | — | `LinksOracle.elm` |
| 494 | `links_mismatch` | `linkstab` | `main` | — | `refuse missing field user` | — | `links_mismatch.elm` |
| 495 | `links_notlist` | `linkstab` | `main` | — | `refuse cannot unify number with` | — | `links_notlist.elm` |
| 496 | `links_dup` | `linkstab` | `main` | — | `refuse a record field label must be defined once: `user` is defined twice` | — | `links_dup.elm` |
| 497 | `links_openrender` | `stagereject` | — | `open code cannot be rendered: bind n first` | — | — | `links_openrender.elm` |
| 498 | `links_rigid` | `stagereject` | — | `type variable a is rigid (from the signature) and cannot be unified with String` | — | — | `links_rigid.elm` |
| 499 | `router_app` | `routerstab` | `main` | `"user 42\|index\|2"` | `app` | — | `App.elm` |
| 500 | `router_types` | `routerstab` | `main` | `router_types` | `types` | — | `App.elm` |
| 501 | `router_main` | `routerstab` | `main` | `"user 42\|404\|user 42"` | `main` | — | `App.elm` |
| 502 | `router_emit_text` | `routerstab` | `main` | `main` | `text RouterEmit router_emit.module` | — | `App.elm` |
| 503 | `router_oracle` | `routerstab` | `main` | `"user=ok:index=ok:miss=ok:table=ok"` | `oracle` | — | `App.elm` |
| 504 | `router_det` | `routerstab` | `main` | `main` | `det RouterEmit` | — | `App.elm` |
| 505 | `router_mismatch` | `routerstab` | `main` | `main` | `refuse router_mismatch.elm unknown name: handleUserz` | — | `App.elm` |
| 506 | `router_badparam` | `routerstab` | `main` | `main` | `refuse1 router_badparam.elm cannot be written as a module` | — | `App.elm` |
| 507 | `router_duplabel` | `routerstab` | `main` | `main` | `refuse router_duplabel.elm a record field label must be defined once: `user` is defined twice` | — | `App.elm` |
| 508 | `letstar` | `expandrow` | — | `expected/letstar.txt` | — | — | `letstar.elm` |
| 509 | `argument` | `expandrow` | — | `expected/argument.txt` | — | — | `argument.elm` |
| 510 | `nesting` | `expandrow` | — | `expected/nesting.txt` | — | — | `nesting.elm` |
| 511 | `letplus` | `expandrow` | — | `expected/letplus.txt` | — | — | `letplus.elm` |
| 512 | `quotes` | `expandrow` | — | `expected/quotes.txt` | — | — | `quotes.elm` |
| 513 | `noedits` | `expandrow` | — | `expected/noedits.txt` | — | — | `noedits.elm` |
| 514 | `hole_synth_adt` | `holerow` | `main` | `"red"` | — | — | `hole_synth_adt.elm` |
| 515 | `hole_synth_record` | `holerow` | `main` | `"\|0"` | — | — | `hole_synth_record.elm` |
| 516 | `hole_synth_fun` | `holerow` | `main` | `0` | — | — | `hole_synth_fun.elm` |
| 517 | `hole_synth_deep` | `holerow` | `main` | `"0\|0"` | — | — | `hole_synth_deep.elm` |
| 518 | `hole_synth_value` | `holerow` | `main` | `0` | — | — | `hole_synth_value.elm` |
| 519 | `hole_unchecked` | `elmerr` | — | `cannot synthesize a term for a hole whose type is not determined by its context` | — | — | `hole_unchecked.elm` |
| 520 | `hole_undetermined` | `elmerr` | — | `cannot synthesize a term for a hole whose type is not determined by its context` | — | — | `hole_undetermined.elm` |
| 521 | `hole_rigid` | `elmerr` | — | `cannot synthesize a term at the rigid type variable` | — | — | `hole_rigid.elm` |
| 522 | `hole_toodeep` | `elmerr` | — | `cannot synthesize a term of type HoleToodeep.L1 after depth 3 - candidates tried: MkL1/1` | — | — | `hole_toodeep.elm` |
| 523 | `hole_never` | `elmerr` | — | `cannot synthesize a term of type Never after depth 3 - candidates tried: (none)` | — | — | `hole_never.elm` |
| 524 | `hole_quote` | `stagereject` | — | `a synthesis hole inside a quote is not supported yet (holesynth U2)` | — | — | `hole_quote.elm` |
| 525 | `hole_toodeep` | `m3row` | `main` | `0` | — | — | `hole_toodeep.elm` |
| 526 | `m3_refuse` | `m3reject` | — | ` + model: 0` | — | — | `m3_refuse.elm` |
| 527 | `hole_toodeep` | `m3det` | `main` | — | — | — | `hole_toodeep.elm` |
| 528 | `hole_rigid` | `m3reject` | — | `cannot synthesize a term at the rigid type variable` | — | — | `hole_rigid.elm` |
| 529 | `hole_undetermined` | `m3reject` | — | `cannot synthesize a term for a hole whose type is not determined by its context` | — | — | `hole_undetermined.elm` |
| 530 | `hole_toodeep` | `m3rdet` | `main` | — | — | — | `hole_toodeep.elm` |
| 531 | `m3_refuse` | `m3k` | — | — | — | — | `m3_refuse.elm` |
| 532 | `m3_refuse` | `m3seed` | — | — | — | — | `m3_refuse.elm` |
| 533 | `m3_refuse` | `m3bad` | — | — | — | — | `m3_refuse.elm` |
| 534 | `m3bench` | `m3bench` | — | — | — | — | — |
| 535 | `m1_handler` | `holerow` | `main` | `"x"` | — | — | `m1_handler.elm` |
| 536 | `m1_multifield` | `holerow` | `main` | `"ab"` | — | — | `m1_multifield.elm` |
| 537 | `m1_nested` | `holerow` | `main` | `"deep"` | — | — | `m1_nested.elm` |
| 538 | `m1_undetermined` | `elmerr` | — | `an annotation hole `_` is not determined by its definition's demands` | — | — | `m1_undetermined.elm` |
| 539 | `m1_rigid` | `elmerr` | — | `an annotation hole `_` cannot be closed over a shape containing a rigid type variable` | — | — | `m1_rigid.elm` |
| 540 | `m1_nonrow` | `elmerr` | — | `an annotation hole `_` was constrained to a type that is not a record row` | — | — | `m1_nonrow.elm` |
| 541 | `m1_twohole` | `elmerr` | — | `two annotation holes `_` would share a row; the interaction is refused` | — | — | `m1_twohole.elm` |
| 542 | `m1_conflicting` | `elmerr` | — | `cannot unify Int with String` | — | — | `m1_conflicting.elm` |
| 543 | `m1_extra_field` | `elmerr` | — | `missing field extra` | — | — | `m1_extra_field.elm` |
| 544 | `m1_unchecked` | `elmerr` | — | `an annotation hole `_` is not closed yet (M1 U2)` | — | — | `m1_unchecked.elm` |
| 545 | `dupfield` | `elmerr` | — | `a record field label must be defined once: `user` is defined twice` | — | — | `dupfield.elm` |
| 546 | `dupinsert` | `elmerr` | — | `a record field label must be defined once: `x` is defined twice` | — | — | `dupinsert.elm` |
| 547 | `w32vunit` | `runmid` | `main` | `160` | — | — | `w32vunit.elm` |
| 548 | `w32biglit` | `runmid` | `main` | `300000000` | — | — | `w32biglit.elm` |
| 549 | `liftselfloop` | `runmid` | `main` | `50002` | — | — | `liftselfloop.elm` |
| 550 | `sh64shr` | `runmid` | `main` | `32768` | — | — | `sh64shr.elm` |
| 551 | `sh64cnt` | `runmid` | `main` | `1` | — | — | `sh64cnt.elm` |
| 552 | `sh64shl` | `runmid` | `main` | `8192` | — | — | `sh64shl.elm` |
| 553 | `sh64sign` | `runmid` | `main` | `3` | — | — | `sh64sign.elm` |
| 554 | `w32clos` | `run` | `main` | `42` | — | — | `w32clos.elm` |
| 555 | `wasm2string` | `runmid` | `main` | `"6:5"` | — | — | `wasm2string.elm` |
| 556 | `streamref` | `runmid` | `main` | `S542` | — | — | `streamref.elm` |
| 557 | `nested` | `jsrun` | `main` | `7` | — | — | `nested.elm` |
| 558 | `w32vunit` | `jsrun` | `main` | `160` | — | — | `w32vunit.elm` |
| 559 | `w32biglit` | `jsrun` | `main` | `300000000` | — | — | `w32biglit.elm` |
| 560 | `w32clos` | `jsrun` | `main` | `42` | — | — | `w32clos.elm` |
| 561 | `dictbasic` | `jsrun` | `main` | `-1956` | — | — | `dictbasic.elm` |
| 562 | `setops` | `jsrun` | `main` | `168` | — | — | `setops.elm` |
| 563 | `sh64shr` | `jsrun` | `main` | `32768` | — | — | `sh64shr.elm` |
| 564 | `sh64cnt` | `jsrun` | `main` | `1` | — | — | `sh64cnt.elm` |
| 565 | `sh64shl` | `jsrun` | `main` | `8192` | — | — | `sh64shl.elm` |
| 566 | `sh64sign` | `jsrun` | `main` | `3` | — | — | `sh64sign.elm` |
| 567 | `wasm2string` | `jsrun` | `main` | `"6:5"` | — | — | `wasm2string.elm` |
| 568 | `liftself` | `jsrun` | `main` | `515` | — | — | `liftself.elm` |
| 569 | `liftselfloop` | `jsrun` | `main` | `50002` | — | — | `liftselfloop.elm` |
| 570 | `asyncorder` | `jsrun` | `main` | `"file,ran"` | — | — | `asyncorder.elm` |
| 571 | `asyncpure` | `jsrun` | `main` | `"abc"` | — | — | `asyncpure.elm` |
| 572 | `dirunit` | `jsrun` | `main` | `"alpha.txt,beta.txt,gamma/"` | — | — | `dirunit.elm` |
| 573 | `fastexec` | `jsrun` | `main` | `"0\|hi\n\|"` | — | — | `fastexec.elm` |
| 574 | `nowunit` | `jsrun` | `main` | `"now-ok order-ok"` | — | — | `nowunit.elm` |
| 575 | `statplus` | `jsrun` | `main` | `"statplus-ok"` | — | — | `statplus.elm` |
| 576 | `statunit` | `jsrun` | `main` | `"s12-ok nd-ok reg-ok treg-ok mtime-ok s8-ok dir-ok nfile-ok tdir-ok miss-ok"` | — | — | `statunit.elm` |
| 577 | `streamref` | `jsrun` | `main` | `S542` | — | — | `streamref.elm` |
| 578 | `taskpure` | `jsrun` | `main` | `42` | — | — | `taskpure.elm` |
| 579 | `taskseq` | `jsrun` | `main` | `6` | — | — | `taskseq.elm` |
| 580 | `execenv` | `jsrun` | `main` | `"hello\|1\|/tmp"` | — | — | `execenv.elm` |
| 581 | `taskattempt` | `jsrun` | `main` | `"boom"` | — | — | `taskattempt.elm` |
| 582 | `nested` | `jsfallback` | `main` | `7` | — | — | `nested.elm` |
| 583 | `a3_given_show` | `givenrow` | `main` | `"7!"` | — | — | `a3_given_show.elm` |
| 584 | `a3_given_decode` | `givenrow` | `main` | `"40"` | — | — | `a3_given_decode.elm` |
| 585 | `a3_given_here` | `givenrow` | `main` | `42` | — | — | `a3_given_here.elm` |
| 586 | `a3_given_parked` | `givenrow` | `main` | `15` | — | — | `a3_given_parked.elm` |
| 587 | `a3_given_ambig` | `givenreject` | — | `ambiguous instance for A3GivenAmbiglib.Show a: A3GivenAmbig, A3GivenAmbiglib` | — | — | `a3_given_ambig.elm` |
| 588 | `a3_given_none` | `elmerr` | — | `no instance for A3GivenNone.Decode a` | — | — | `a3_given_none.elm` |
| 589 | `a3_given_wrong` | `elmerr` | — | `no instance for A3GivenWrong.Show Bool matches A3GivenWrong.showInt : A3GivenWrong.Show Int` | — | — | `a3_given_wrong.elm` |
| 590 | `a3_given_rank2` | `elmerr` | — | `a `type` binder is allowed only in a function's argument or result position, a record field, or a let annotation` | — | — | `a3_given_rank2.elm` |
| 591 | `a3_given_wildcard` | `givenreject` | — | `cannot unify a with A3GivenWildcard.Show a` | — | — | `a3_given_wildcard.elm` |
| 592 | `given_alt` | `given_alt` | `main` | `"7\|none"` | — | — | `GivenAlt.elm` |
| 593 | `given_codec` | `given_codec` | `main` | `"42\|hi"` | — | — | `GivenCodec.elm` |
| 594 | `given_codec_parametric` | `elmerr` | — | `no instance for GivenCodecParametric.Codec a` | — | — | `GivenCodecParametric.elm` |
| 595 | `hkt_id` | `run` | `main` | `"ok"` | — | — | `hkt_id.elm` |
| 596 | `hkt_wrap` | `run` | `main` | `"5"` | — | — | `hkt_wrap.elm` |
| 597 | `hkt_param` | `run` | `main` | `"1:2"` | — | — | `hkt_param.elm` |
| 598 | `hkt_flip` | `run` | `main` | `"1"` | — | — | `hkt_flip.elm` |
| 599 | `hkt_alias` | `run` | `main` | `"1"` | — | — | `hkt_alias.elm` |
| 600 | `hkt_arity` | `elmerr` | — | `f is applied to 1 argument and to 2` | — | — | `hkt_arity.elm` |
| 601 | `hkt_role` | `elmerr` | — | `type Bad gives f two kind roles: it is applied as a type constructor and used as a record tail` | — | — | `hkt_role.elm` |
| 602 | `hkt_typepos` | `elmerr` | — | `f is applied as a type constructor elsewhere in this annotation and cannot also be used as a type` | — | — | `hkt_typepos.elm` |
| 603 | `hkt_domain` | `elmerr` | — | `a type constructor variable may not take a constructor variable as an argument` | — | — | `hkt_domain.elm` |
| 604 | `hkt_binder` | `run` | `main` | `"ok"` | — | — | `hkt_binder.elm` |
| 605 | `hkt_binder_arity` | `elmerr` | — | `f is applied to 1 argument and to 2` | — | — | `hkt_binder_arity.elm` |
| 606 | `hkt_binder_typepos` | `elmerr` | — | `f is applied as a type constructor elsewhere in this annotation and cannot also be used as a type` | — | — | `hkt_binder_typepos.elm` |
| 607 | `hkt_binder_rigid` | `elmerr` | — | `type variable f is rigid (from the signature) and cannot be unified with List` | — | — | `hkt_binder_rigid.elm` |
| 608 | `hkt_binder_escape` | `elmerr` | — | `the polymorphic binder's type variable escapes its position` | — | — | `hkt_binder_escape.elm` |
| 609 | `hkt_binder_arity2` | `run` | `main` | `"1"` | — | — | `hkt_binder_arity2.elm` |
| 610 | `hkt_wrongarg` | `elmerr` | — | `Int is a type, not a type constructor: Wrapped's parameter f expects Type -> Type` | — | — | `hkt_wrongarg.elm` |
| 611 | `hkt_overapply` | `elmerr` | — | `f has kind Type -> Type but is applied to 2 arguments` | — | — | `hkt_overapply.elm` |
| 612 | `hkt_mismatch` | `elmerr` | — | `cannot unify Prelude.Maybe with List` | — | — | `hkt_mismatch.elm` |
| 613 | `hkt_functor_list` | `run` | `main` | `"1,2"` | — | — | `hkt_functor_list.elm` |
| 614 | `hkt_functor_maybe` | `run` | `main` | `"7"` | — | — | `hkt_functor_maybe.elm` |
| 615 | `hkt_functor_wrongarity` | `elmerr` | — | `Map has kind Type -> Type -> Type but Functor's parameter f expects Type -> Type` | — | — | `hkt_functor_wrongarity.elm` |
| 616 | `hkt_functor_wrongtype` | `elmerr` | — | `cannot unify List Int with Prelude.Maybe number` | — | — | `hkt_functor_wrongtype.elm` |
| 617 | `hkt_functor_ambig` | `elmerr` | — | `ambiguous instance for HktFunctorAmbig.Functor f: HktFunctorAmbig, HktFunctorAmbig` | — | — | `hkt_functor_ambig.elm` |
| 618 | `hkt_peruse` | `run` | `main` | `"2\|s"` | — | — | `hkt_peruse.elm` |
| 619 | `hkt_noarity` | `elmerr` | — | `cannot unify number with List Int Int` | — | — | `hkt_noarity.elm` |
| 620 | `hkt_partial_saturated` | `elmerr` | — | `List is a type, not a type constructor: Functor's parameter f expects Type -> Type` | — | — | `hkt_partial_saturated.elm` |
| 621 | `hkt_partial_overapply` | `elmerr` | — | `cannot unify f with HktPartialOverapply.Const Int String` | — | — | `hkt_partial_overapply.elm` |
| 622 | `p0_bare` | `elmerr` | — | `cannot unify a with P0Bare.Const a` | — | — | `p0_bare.elm` |
| 623 | `p0_bare_builtin` | `elmerr` | — | `cannot unify a with List` | — | — | `p0_bare_builtin.elm` |
| 624 | `p0_bare_undecl` | `elmerr` | — | `cannot unify a with P0BareUndecl.Foo` | — | — | `p0_bare_undecl.elm` |
| 625 | `p0_bare_jsarray` | `elmerr` | — | `cannot unify a with P0BareJsArray.JsArray` | — | — | `p0_bare_jsarray.elm` |
| 626 | `p0_bare_word` | `p0_bare_word` | `main` | `0` | — | — | `p0_bare_word.elm` |
| 627 | `xmod-use` | `midrun` | `main` | `34` | — | — | `xmod-use.elm` |
| 628 | `xmod-use-w32` | `midrun32` | `main` | `34` | — | — | `xmod-use.elm` |
| 629 | `xmod-shadow` | `midrun` | `main` | `12` | — | — | `xmod-shadow.elm` |
| 630 | `xmod-pass` | `midrun` | `main` | `3` | — | — | `xmod-pass.elm` |
| 631 | `xmod-mutual` | `midrun` | `main` | `7` | — | — | `xmod-mutual.elm` |
| 632 | `xmod-valslocal` | `midrun` | `main` | `1` | — | — | `xmod-valslocal.elm` |
| 633 | `xmod-mismatch` | `midrefuse` | — | `needs *LinkBase.Link, got *Link` | — | — | `xmod-mismatch.elm` |
| 634 | `xmod-private` | `midrefuse` | — | `which module Priv does not` | — | — | `xmod-snoop.elm` |
| 635 | `xmod-mutual-byvalue` | `midrefuse` | — | `contains itself BY VALUE (A -> CycB.B -> A)` | — | — | `xmod-mneg.elm` |
| 636 | `xmod-union-param` | `midrefuse` | — | `'U.Box b' — a struct local whose reference field sits in a union block` | — | — | `xmod-uparam.elm` |
| 637 | `xmod-union-local` | `midrefuse` | — | `'U.Box b' — a struct local whose reference field sits in a union block` | — | — | `xmod-ulocal.elm` |
| 638 | `xmod-dup` | `midrefuse` | — | `is exported by two modules` | — | — | `xmod-dup.elm` |
| 639 | `xmod-unexp` | `midrefuse` | — | `which module Unex does not export` | — | — | `xmod-unexp.elm` |
| 640 | `xmod-dotted` | `midrefuse` | — | `is dotted` | — | — | `xmod-dotted.elm` |
| 641 | `xmod-fptr` | `midrefuse` | — | `is not a type of module` | — | — | `xmod-fptr.elm` |
| 642 | `xmod-privsig` | `midrefuse` | — | `but module Privsig does` | — | — | `xmod-privsig.elm` |
| 643 | `xmod-rt` | `midrun` | `main` | `741` | — | — | `xmod-rt.elm` |
| 644 | `xmod-rt-w32` | `midrun32` | `main` | `741` | — | — | `xmod-rt.elm` |
| 645 | `xmod-rtpriv` | `midrefuse` | — | `which module Rt does not export` | — | — | `xmod-rtpriv.elm` |
| 646 | `enumconst` | `midrun` | `main` | `1801` | — | — | `enumconst.elm` |
| 647 | `xmod-enum` | `midrun` | `main` | `453` | — | — | `xmod-enum.elm` |
| 648 | `enum-noconst` | `midrefuse` | — | `enum 'RootKind' has no constant 'pt'` | — | — | `enum-noconst.elm` |
| 649 | `xmod-rtext` | `midrun` | `main` | `909` | — | — | `xmod-rtext.elm` |
| 650 | `widthsel` | `midrun` | `main` | `8` | — | — | `widthsel.elm` |
| 651 | `widthsel-w32` | `midrun32` | `main` | `4` | — | — | `widthsel.elm` |
| 652 | `hkt_example` | `hkt_example` | `main` | `"1,2\|6,8"` | — | — | `Functor.elm` |
| 653 | `lens_example` | `lens_example` | `main` | `"36\|7\|37\|36\|jo!\|TTTTTTT\|n=36"` | — | — | `LensExample.elm` |
| 654 | `lens_dict_proj` | `lens_dict_proj` | `main` | `"42\|42\|7"` | — | — | `lens_dict_proj.elm` |
| 655 | `lens_dict_case` | `lens_dict_case` | `main` | `"36"` | — | — | `lens_dict_case.elm` |
| 656 | `lens_view_const` | `lens_view_const` | `main` | `"ada\|ada\|36"` | — | — | `lens_view_const.elm` |
| 657 | `aliassador_case` | `aliasrun` | `main` | `"7"` | — | — | `aliassador_case.elm` |
| 658 | `aliassador_funarg` | `aliasrun` | `main` | `"3"` | — | — | `aliassador_funarg.elm` |
| 659 | `aliassador_wild` | `aliasrun` | `main` | `"3"` | — | — | `aliassador_wild.elm` |
| 660 | `aliassador_poly` | `aliasrun` | `main` | `"42"` | — | — | `aliassador_poly.elm` |
| 661 | `aliassador_xmod` | `aliasrun2` | `main` | `"5"` | — | — | `aliassador_xmod.elm` |
| 662 | `aliassador_xqualrun` | `aliasrun2` | `main` | `"5"` | — | — | `aliassador_xqualrun.elm` |
| 663 | `aliassador_nest` | `aliasreject` | — | `the record-alias constructor `C` carries no tag to test` | — | — | `aliassador_nest.elm` |
| 664 | `aliassador_as` | `aliasrun` | `main` | `"10"` | — | — | `aliassador_as.elm` |
| 665 | `aliassador_xqual` | `aliasreject` | — | `unknown name: AliassadorXaux.W` | — | — | `aliassador_xqual.elm` |
| 666 | `aliassador_xas` | `aliasreject` | — | `unknown name: Y.W` | — | — | `aliassador_xas.elm` |
| 667 | `gadtrec` | `elmerr` | — | `the result type of constructor `Mk` is not `T`` | — | — | `gadtrec.elm` |
| 668 | `gadtrec_alias` | `elmerr` | — | `the result type of constructor `Mk` is not `T`` | — | — | `gadtrec_alias.elm` |

---
Generated from `tests/elm-fixtures/run-elm-gate.sh`; 668 checks.
