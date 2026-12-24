(twice) := util

twice := fn(x : u64) -> u64 { x + x + 1 }
main := fn() -> u64 { twice(20) + util::twice(1) }
## Compiled alone (the corpus walk), this file names a module it does not have.
## expect: reject
