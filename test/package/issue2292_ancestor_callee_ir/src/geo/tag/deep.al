pub by_brand := fn(x : u64) -> u64 { u64(near(x + 1)) }
## Compiled alone (the corpus walk), this file names modules it does not have.
## expect: reject
