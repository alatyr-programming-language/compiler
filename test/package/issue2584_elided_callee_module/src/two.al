take := fn(ar : ptr(mut Arena), x : u64, y : u64 = 12) -> u64 { x + y }
plain := fn(ar : ptr(mut Arena), x : u64, y : u64 = 12) -> u64 { x + y }
pub far := fn(ar : ptr(mut Arena), x : u64, y : u64 = 12) -> u64 { x + y }
pub run := fn(ar : ptr(mut Arena)) -> u64 { if take(40) == plain(40) { far(40) } else { 0 } }
## Compiled alone (the corpus walk), this module file is a program with no entry declaration.
## expect: reject
