pub Key := enum { A(u64, u64), C }
pub Tag := enum { A(u64, u64), C }
pub z := fn() -> u64 { 16 }
## Compiled alone (the corpus walk), this module file is a program with no entry declaration.
## expect: reject
