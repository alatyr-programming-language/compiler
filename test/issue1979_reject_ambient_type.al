## e2e / issue #1979 — an elided concrete allocator parameter filled from an ambient of another type.
##
## Functions §5.5, Memory §5.2.1 (MEM-15): an allocator parameter `ptr(mut X)` with a concrete `X` is
## elidable, and the argument the elision supplies MUST have type `ptr(mut X)`; otherwise the call is
## ill-formed, a located Semantic diagnostic naming both types, and no conversion applies. Here the
## ambient `m` is the `std::os` arena handle, not an `Arena`, so `f(42)` is refused at its line.
##
## Parent `c4bfbb90` (x86_64, omen): `check` rc 0, built rc 0 and ran to 42 where a refusal was due.
f := fn(a : ptr(mut Arena), x : u64) -> u64 { x }
main := fn() -> u64 {
  match std::os::arena(65536) {
    Result::Ok(m) => {
      mut n : u64 = 0
      alloc::with(m) { n = f(42) }
      fm := std::os::free(m)
      return n
    }
    Result::Err(e) => { return 101 }
  }
}
## expect: reject "the ambient allocator supplies `ptr(mut OsArena)`" "at line 14"
