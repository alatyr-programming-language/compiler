near := fn(x : u64) -> u64 { x + 10 }
own := fn(x : u64) -> u64 { x + 200 }
imp := fn(x : u64) -> u64 { x + 300 }
only := fn(x : u64) -> u64 { x + 400 }
pub here := fn(x : u64) -> u64 { near(x) + own(x) + imp(x) + only(x) }
## Compiled alone (the corpus walk), this file names modules it does not have.
## expect: reject
