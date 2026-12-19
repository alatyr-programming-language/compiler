## The root: an import alias of `m::two` and a qualified call of `m::mk` in one expression.
## Compiled alone (the corpus walk), this file names a module `m` it does not have.
t2 := m::two

main := fn() -> u64 { m::mk() * t2() }
## expect: reject
