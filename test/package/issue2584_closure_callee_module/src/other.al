ap := fn(f : u64, x : u64) -> u64 { f + x }
pub run := fn() -> u64 { ap(x = 2, f = 10) }
## Compiled alone (the corpus walk), this module file is a program with no entry declaration.
## expect: reject
