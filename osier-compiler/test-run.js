// M1a test runner: builds/loads test-compiler.js (from src/TestMain.elm),
// collects the `report` port output, prints it, and exits nonzero if any
// assertion FAILed.
//
//   ELM_HOME=.elm-cache elm make src/TestMain.elm --output=test-compiler.js
//   node test-run.js
//
// TESTMAIN_FILTER=<substring> selects the assertions whose NAME contains it
// (ledger #992): the rows that do not match are not printed, and TestMain's own
// transcript ends with "N of M assertions passed (filtered)".  The FAIL count
// and its exit code are unchanged; a filter that matches NO row exits 2,
// because "0 assertions" is a vacuous green, not a pass.

'use strict';

const fs = require('fs');
const path = require('path');
const { Elm } = require('./test-compiler.js');

// M1: the runtime surface text — passed as TestMain's flag so the harness's
// census rows read the SAME moved text the compiler reads (run.js parity).
// Read via __dirname, CWD-independent.
//
// THE RUNTIME IS A LIST OF PARTS (mid-c modules S3), and TestMain's text rows
// read ONE text — so this lane hands them the parts' CONCATENATION, which is
// the module: part 1 opens it (`module Rt`, the export block, the declarations)
// and the rest are headerless fragments of the same module, so the union is the
// bytes the one-file runtime.mid used to be.  The S3 rows in TestMain build
// their own two-part texts with `Rt.loadArmParts`; this flag stays one text
// because `Rt.loadArm` does.  THE LIST is `tools/rt-split.py`'s cut, in order.
const RUNTIME_PARTS = ['runtime.mid', 'runtime-literals.mid', 'runtime-registry.mid', 'runtime-boot.mid', 'runtime-alloc.mid', 'runtime-nursery.mid', 'runtime-float.mid', 'runtime-roots.mid', 'runtime-apply.mid', 'runtime-effect.mid'];
const runtimeMid = RUNTIME_PARTS
  .map((n) => fs.readFileSync(path.join(__dirname, n), 'utf8'))
  .join('');

// --only's TestMain twin (empty = the whole suite).
const filter = process.env.TESTMAIN_FILTER || '';

const app = Elm.TestMain.init({ flags: { runtimeMid, filter } });

let lines = [];
app.ports.report.subscribe((msg) => {
  lines = msg.split('\n');
});

// Port Cmd messages are delivered on a later tick, so collect then print.
setTimeout(() => {
  for (const l of lines) {
    process.stdout.write(l + '\n');
  }
  const fails = lines.filter((l) => l.startsWith('FAIL')).length;
  const ran = lines.filter((l) => /^(PASS|FAIL) /.test(l)).length;
  if (fails > 0) {
    process.stderr.write(`\n${fails} FAILED assertion(s)\n`);
    process.exit(1);
  } else if (filter !== '') {
    if (ran === 0) {
      process.stderr.write(`\nTESTMAIN_FILTER='${filter}' matched no assertion\n`);
      process.exit(2);
    }
    // TestMain already printed the "N of M assertions passed (filtered)" tail.
    process.exit(0);
  } else {
    const total = lines.length;
    process.stdout.write(`\nAll ${total} assertions passed.\n`);
    process.exit(0);
  }
}, 500);
