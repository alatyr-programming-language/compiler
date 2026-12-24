(twice, LIMIT) := util

(LIMIT) := other
main := fn() -> u64 { twice(20) + LIMIT }
## Compiled alone (the corpus walk), this file names a module it does not have.
## expect: reject
