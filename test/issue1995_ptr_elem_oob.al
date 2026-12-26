## e2e / #1995 — `ptr(xs[i])` checks its index like the read `xs[i]` (Types §6.4): out of range traps.
rd := fn(i : usize) -> u64 { xs : [u64; 3] = [1, 2, 3]; p := ptr(xs[i]); deref(p) }
main := fn() -> u64 { rd(3) }
## expect: trap
