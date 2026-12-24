## Compiled alone (the corpus walk), this file names a module `m` it does not have.
## expect: reject
pid := @abi(syscall) fn(n : i64) -> i64
(a, b) := m
brk := @abi(syscall) fn(n : usize, at : usize) -> ptr(mut bits8)
(c, d) := m
main := fn() -> u64 { a() + b() + c() + d() }
