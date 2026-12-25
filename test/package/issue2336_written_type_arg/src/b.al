## Issue #2336: a part of the package; `package.al` states the case. A file of its own is no program.
## expect: reject
pub Box := fn(T : type) -> type { struct { v : T } }
pub mk := fn(T : type, x : T) -> Box(T) { return Box(T)(v = x) }
pub pk := fn(b : Box(u64), T : type, x : T) -> u64 { return b.v + 34 + u64(x) }
