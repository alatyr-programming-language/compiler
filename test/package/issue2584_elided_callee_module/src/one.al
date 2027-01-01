pub far := fn(ar : ptr(mut Arena), x : u64, y : u64 = 2) -> u64 { x + y }
## Compiled alone (the corpus walk), this module file is a program with no entry declaration.
## expect: reject
