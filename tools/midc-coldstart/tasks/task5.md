<!-- harness: module=Roots entry=keepv args="5" -->

# Task 5 — a rooted array across a collection

You are writing one foreign module for an Osier program that needs to hold a
value across a forced garbage collection and read it back afterwards.

## Interface (fixed — the Osier side is already written against it)

- module name: `Roots`
- exported defun: `Roots.keepv`, signature `val -> val`
- the argument is a boxed integer; the result is a boxed integer

## The runtime primitives you may use

- `allocvec(n)` — allocate a vector of `n` value slots, returns a raw word (the
  vector's address).
- `vecstore(v, i, x)` / `vecload(v, i)` — store and load slot `i` of a vector.
- `allocraw(n)` — allocate `n` raw bytes from the runtime.
- `mknil` — the nil value.
- `mknum(w)` / `payload(v, i)` — box a word / read a word out of a box.

## What it must do

1. Allocate a two-slot vector, store the argument in slot 0.
2. **Force the collector to run** by allocating in a loop (a few thousand small
   raw blocks), *while the vector is live*. The point of the task is that the
   collector must be able to find the vector and the value inside it, so the
   vector and the value must be rooted for the whole span — use the language's
   rooting form, `withroots [x] { ... }`, around the region that allocates.
3. After the churn, read slot 0 back, add 1 to its integer, store that in
   slot 1, and return it boxed.

The churn loop must be a defun of its own that terminates (a self-recursive
`recur` loop counting down to zero is the usual shape).

## Deliverable

Write the module to `<outdir>/task5.mid` and make it compile (the exact command
is given at the end of this prompt). Iterate until it passes. Do not create any
other file.
