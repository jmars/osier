<!-- harness: module=Loop entry=sumv args="5" -->

# Task 3 — a word loop summing into a boxed value

You are writing one foreign module for an Osier program that wants the sum
`1 + 2 + ... + n`.

## Interface (fixed — the Osier side is already written against it)

- module name: `Loop`
- exported defun: `Loop.sumv`, signature `val -> val`
- the argument is a boxed integer `n`; the result is a boxed integer

## What it must do

1. Loop `i` from 1 to `n` inclusive, accumulating the running total.
2. **The running total stays a boxed value (`val`) the whole way.** The Osier
   side is going to inspect it as a `Val`, and the accumulator is part of the
   module's contract, so it may not be an unboxed integer that is only boxed at
   the very end.
3. Return the total.

A note on the loop counter: it is an integer index, not a value the collector
cares about.

## Deliverable

Write the module to `<outdir>/task3.mid` and make it compile (the exact command
is given at the end of this prompt). Iterate until it passes. Do not create any
other file.
