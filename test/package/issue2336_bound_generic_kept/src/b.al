pub Box := fn(T : type) -> type { struct { v : T } }
pub mk := fn(T : type, x : T) -> Box(T) { return Box(T)(v = x) }
pub id := fn(T : type, b : Box(T)) -> u64 { return 17 }
## A library module of the package: compiled alone it has no `main`.
## expect: reject
