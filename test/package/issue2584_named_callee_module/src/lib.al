mut N : u64 = 0
pub tick := fn() -> u64 { N = N + 1 ; N }
pub diff := fn(a : u64, b : u64) -> u64 { a - b }
## Compiled alone (the corpus walk), this module file is a program with no entry declaration.
## expect: reject
