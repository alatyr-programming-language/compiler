id := fn(T : type, x : T) -> u64 { return 7 }
pub own := fn() -> u64 { return id(u64, 4) }
## A library module of the package: compiled alone it has no `main`.
## expect: reject
