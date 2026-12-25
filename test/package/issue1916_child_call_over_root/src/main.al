## Compiled alone (the corpus walk), this file names modules it does not have.
## expect: reject
main := fn() -> u64 { a::go() + x::f(3) }
