pub P := struct { a : u64 }
pub twice := fn(x : u64) -> u64 { x * 2 }
pub thrice := inner::thrice
half := fn(x : u64) -> u64 { x }
## Compiled alone (the corpus walk), this file names a module it does not have.
## expect: reject
