#!/usr/bin/env node
// tools/elm-expand.js — the NODE side of the expansion seam.  It owns the
// filesystem; the rewriting itself is Elm (src/ExpandMain.elm + src/Expand.elm,
// compiled to .expand/expand.js by tools/elm-make-expanded.sh).
//
//   node tools/elm-expand.js tree <expand.js> <src-dir> <out-dir>
//   node tools/elm-expand.js one  <expand.js> <file>
//
// `tree` expands every *.elm under <src-dir> and writes each one to the same
// relative path under <out-dir> (which the caller has already cleared).
// `one` expands a single file and writes the result to stdout.
//
// A module the front end REFUSES is a HARD ERROR here, with the parser's own
// words: writing a half-expanded tree would surface as an elm syntax error at
// a position nobody can trace back to the construct that caused it.

'use strict';

const fs = require('fs');
const path = require('path');

const [, , mode, expandJs, ...rest] = process.argv;

if (!mode || !expandJs || rest.length === 0) {
  process.stderr.write(
    'usage: elm-expand.js tree <expand.js> <src-dir> <out-dir>\n' +
      '       elm-expand.js one  <expand.js> <file>\n'
  );
  process.exit(2);
}

const { Elm } = require(path.resolve(expandJs));

function collect(dir, acc) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) collect(full, acc);
    else if (entry.name.endsWith('.elm')) acc.push(full);
  }
  return acc;
}

function fail(message) {
  process.stderr.write(`elm-expand: ${message}\n`);
  process.exit(1);
}

if (mode === 'tree') {
  const [srcDir, outDir] = rest;
  if (!outDir) fail('tree needs <src-dir> and <out-dir>');

  const files = collect(path.resolve(srcDir), []).sort();
  const inputs = files.map((file) => ({
    path: path.relative(path.resolve(srcDir), file),
    text: fs.readFileSync(file, 'utf8'),
  }));

  const app = Elm.ExpandMain.init({ flags: inputs });
  app.ports.filesOut.subscribe((outputs) => {
    for (const out of outputs) {
      if (out.error) fail(`${path.join(srcDir, out.path)}: ${out.error}`);
    }
    for (const out of outputs) {
      const target = path.join(outDir, out.path);
      fs.mkdirSync(path.dirname(target), { recursive: true });
      fs.writeFileSync(target, out.text);
    }
    process.exit(0);
  });
} else if (mode === 'one') {
  const [file] = rest;
  const text = fs.readFileSync(file, 'utf8');
  const app = Elm.ExpandMain.init({ flags: [{ path: path.basename(file), text }] });
  app.ports.filesOut.subscribe((outputs) => {
    const out = outputs[0];
    if (!out || out.error) fail(`${file}: ${out ? out.error : 'no output'}`);
    process.stdout.write(out.text);
    process.exit(0);
  });
} else {
  fail(`unknown mode "${mode}"`);
}
