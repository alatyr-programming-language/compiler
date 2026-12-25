## Issue #2336: a part of the package; `package.al` states the case. A file of its own is no program.
## expect: reject
pub Bag := fn(T : type) -> type { struct { a : T, b : T } }
pub mk := fn(T : type, x : T) -> Bag(T) { return Bag(T)(a = x, b = x) }
pub pk := fn(T : type, b : b::Box(T), p : u64, q : u64) -> u64 { return 1 }
