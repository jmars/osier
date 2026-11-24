<!-- harness: module=Sys entry=getppidv args="1" -->

# Task 1 — an extern syscall wrapper returning a boxed int

You are writing one foreign module for an Osier program. The Osier side needs a
function that answers "the parent process id, plus this number, as a boxed value".

## Interface (fixed — the Osier side is already written against it)

- module name: `Sys`
- exported defun: `Sys.getppidv`, signature `val -> val`
- the argument is a boxed integer; the result is a boxed integer

## What it must do

1. Call the C library function `getppid()` (it takes no arguments and returns a
   C `int`). It is not one of the symbols the compiler already knows, so you must
   declare it.
2. Add the integer inside the argument to what `getppid()` returned.
3. Return the sum **boxed**, because the caller is Osier code and can only see a
   `val`.

## Deliverable

Write the module to `<outdir>/task1.mid` and make it compile (the exact command
is given at the end of this prompt). Iterate until it passes. Do not create any
other file.
