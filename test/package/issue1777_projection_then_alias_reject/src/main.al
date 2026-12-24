(f, h) := b
f := a::f

main := fn() -> u64 { f() + h() }
## Compiled alone (the corpus walk), this file names a module it does not have.
## expect: reject
