pub C := enum { R, G, B }
pub start := fn() -> C { return C.R }
## expect: reject
