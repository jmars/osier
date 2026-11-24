<!-- harness: module=Flt entry=fmt args="1" -->

# Task 4 — a float at the FFI edge

You are writing one foreign module for an Osier program that wants a number
formatted to two decimal places by libc.

## Interface (fixed — the Osier side is already written against it)

- module name: `Flt`
- exported defun: `Flt.fmt`, signature `val -> val`
- the argument is a boxed integer (ignore it); the result is a **string**, which
  crosses back to Osier as a `val`

## The runtime primitives you may use

- `allocraw(n)` — allocate `n` raw bytes from the runtime, returns a raw word
  (a pointer). This is the runtime's own allocator; do not `malloc`.
- `rawstr("...")` — the address of a static NUL-terminated C string, as a raw
  word. This is what a `char *` argument wants.
- `mkstr(buf, n)` — build a string value from a raw byte buffer and a length.

## What it must do

1. Declare the libc function `strfromd(str, n, fmt, x)`: it writes a formatted
   `double` into the buffer `str` of at most `n` bytes using the printf format
   `fmt`, and returns how many bytes it wrote.
2. Compute the `double` `1.5` **as a floating-point division of two integer
   literals converted to float** (`3 / 2`), not as a written-out float literal —
   the point of the task is the arithmetic at the boundary.
3. Allocate 16 raw bytes, call `strfromd` with them and the format `"%.2f"`, and
   turn the buffer plus the returned length into a string.

## Deliverable

Write the module to `<outdir>/task4.mid` and make it compile (the exact command
is given at the end of this prompt). Iterate until it passes. Do not create any
other file.
