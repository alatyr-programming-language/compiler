main := fn() -> u64 { m::run() + other::z() }
## Compiled alone (the corpus walk), this file names modules it does not have.
## expect: reject
