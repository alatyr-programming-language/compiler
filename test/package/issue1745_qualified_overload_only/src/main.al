main := fn() -> u64 { m::pick(u64(40)) + m::pick(u8(1)) }
## Compiled alone (the corpus walk), this file names a module `m` it does not have.
## expect: reject
