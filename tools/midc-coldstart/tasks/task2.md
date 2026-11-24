<!-- harness: module=Mem entry=pollv args="1" -->

# Task 2 — a struct written through its fields, handed to a C function

You are writing one foreign module for an Osier program that wants to ask the
kernel "is this file descriptor ready?".

## Interface (fixed — the Osier side is already written against it)

- module name: `Mem`
- exported defun: `Mem.pollv`, signature `val -> val`
- the argument is a boxed integer (ignore it); the result is a boxed integer

## What it must do

1. Declare a struct that matches libc's `struct pollfd` **field for field and
   width for width**, exactly as `/usr/include/sys/poll.h` has it:

   ```c
   struct pollfd { int fd; short events; short revents; };
   ```

   (`int` is 4 bytes, `short` is 2, and the fields sit at byte offsets 0, 4, 6.)

2. Declare the libc function `poll(fds, nfds, timeout)`: it takes a pointer to
   the array of `struct pollfd`, a count, and a millisecond timeout, and returns
   an `int`.
3. Build one such struct in a local, write a **bogus** descriptor number
   (so the kernel reports `POLLNVAL` for it), ask for `POLLIN`, and pass the
   struct's address to `poll` with a count of 1 and a timeout of 0.
4. Read `revents` back out of the struct, add it to what `poll` returned, and
   return that **boxed**.

## Deliverable

Write the module to `<outdir>/task2.mid` and make it compile (the exact command
is given at the end of this prompt). Iterate until it passes. Do not create any
other file.
