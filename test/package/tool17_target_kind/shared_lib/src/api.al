pub probe := fn() -> u64 { return 42 }
## #1992: a library's API function keeps its own symbol though nothing in the package calls it, also when
## its signature holds a view of narrow elements (Modules §6.4).
pub sum8 := fn(xs : Slice(u8)) -> usize { xs.len }
## expect: reject
