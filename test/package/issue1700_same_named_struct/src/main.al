m := a
param := fn(in out s : a::S) { a::add(s.n, 2) }
path := fn() -> u64 { mut s := a::S(n = 13, m = 0) ; a::add(s.n, 1) ; param(s) ; s.n }
alias := fn() -> u64 { mut s := m::S(n = 20, m = 0) ; m::add(s.n, 1) ; s.n }
main := fn() -> u64 { path() + alias() + p::projected() }
## Compiled alone (the corpus walk), this file names a module it does not have.
## expect: reject
