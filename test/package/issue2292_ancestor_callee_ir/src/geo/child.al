imp := lib::imp
own := fn(x : u64) -> u64 { x + 5 }
by_near := fn(x : u64) -> u64 { near(x) }
by_own := fn(x : u64) -> u64 { own(x) }
by_imp := fn(x : u64) -> u64 { imp(x) }
pub run := fn(x : u64) -> u64 { by_near(x) + by_own(x) + by_imp(x) }
## Compiled alone (the corpus walk), this file names modules it does not have.
## expect: reject
