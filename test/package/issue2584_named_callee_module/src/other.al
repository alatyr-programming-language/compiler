pub add := fn(a : u64, b : u64 = 12) -> u64 { a + b }
pub diff := fn(b : u64, a : u64) -> u64 { b - a }
pub Pt := fn(y : u64, x : u64) -> u64 { x - y }
mut LIMIT : u64 = 0
## Compiled alone (the corpus walk), this module file is a program with no entry declaration.
## expect: reject
