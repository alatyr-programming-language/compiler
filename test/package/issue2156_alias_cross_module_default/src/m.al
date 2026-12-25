## Compiled alone (the corpus walk), this module file is a program with no entry declaration.
## expect: reject
pub f := fn(n : u64, k : u64 = 3) -> u64 { return n + k }
pub nine := fn(k : u64 = 9) -> u64 { return k }
