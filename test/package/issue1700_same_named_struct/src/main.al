m := a
param := fn(in out s : a::S) { a::add(s.n, 2) }
path := fn(n : u64) -> u64 { mut s := a::S(n = 15, m = 0) ; if n == 0 { a::add(s.n, 1) ; param(s) } ; s.n + s.m }
alias := fn(n : u64) -> u64 { mut s := m::S(n = 21, m = 1) ; if n == 0 { m::add(s.n, 1) } ; s.n + s.m }
main := fn() -> u64 { path(1) + alias(1) + p::projected(1) }
## Compiled alone (the corpus walk), this file names a module it does not have.
## expect: reject
