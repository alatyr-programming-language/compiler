## Compiled alone (the corpus walk), this file names modules it does not have.
## expect: reject
x := y
pub go := fn() -> u64 { x::f() }
