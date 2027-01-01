mut N : u64 = 0
pub tick := fn() -> u64 { N = N + 1 ; N }
pub diff := fn(a : u64, b : u64) -> u64 { a - b }
## the conversion `Me(v)` runs, with an effect like any function's
pub Me := brand(u64)
pub to_me := @convert fn(v : u64) -> Me { Me(tick() + 1) }
## Compiled alone (the corpus walk), this module file is a program with no entry declaration.
## expect: reject
