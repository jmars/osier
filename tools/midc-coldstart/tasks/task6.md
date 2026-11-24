<!-- harness: module=Cross entry=go args="5" extra="Crosslib" -->

# Task 6 — a cross-module call

You are writing **two** foreign modules for an Osier program. One of them is a
library, the other is the entry point the Osier side calls, and the entry point
must reach the library's function.

## Interface (fixed — the Osier side is already written against it)

Module 1, the library:

- module name: `Crosslib`
- exported defun: `Crosslib.dbl`, signature `val -> val`
- behaviour: return **twice** the boxed integer it is given

Module 2, the entry point:

- module name: `Cross`
- exported defun: `Cross.go`, signature `val -> val`
- behaviour: return whatever `Crosslib.dbl` returns for its own argument

## What it must do

Two files, each with its own `module` header and `export` block. `Cross.go` must
call the **other module's** exported function — a call across a module boundary,
not a copy of the doubling code. Keep the two modules separate: `Crosslib` must
not be a defun of `Cross`, and `Cross` must not reimplement the doubling.

## Deliverable

Write the two modules to:

- `<outdir>/task6.mid` — the `Cross` module
- `<outdir>/Crosslib.mid` — the `Crosslib` module

and make them compile together (the exact command is given at the end of this
prompt). Iterate until it passes. Do not create any other file.
