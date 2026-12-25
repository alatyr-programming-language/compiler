## Compiled alone (the corpus walk), this file names modules it does not have.
## expect: reject
pub go := fn() -> u64 { x::f() + y::h() }
