pub f := fn(n : u64, k : u64 = 3) -> u64 { return n + k }
pub f := fn(b : bool) -> u64 { if b { return 1 } return 2 }
## Compiled alone (the corpus walk), this module file is a program with no entry declaration.
## expect: reject
