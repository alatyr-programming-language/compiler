## #1913 / #1845 / Functions §5.5, FN-16: inside `alloc::with(amb)`, `dk(ptr(mut other))` can be read
## with the argument binding `ar` (written) or `k` (elided); both readings bind every parameter and
## differ, so the call is ill-formed even though an ambient reaches it. The driver used to splice the
## ambient on the elided shape alone and hide the ambiguity from the checker.
dk := fn(ar : ptr(mut Arena), k : u64 = 7) -> u64 { k }
main := fn() -> u64 {
  bp : ptr(mut bits8) = unchecked bitcast(ptr(mut bits8), 4096)
  mut amb := arena_over(bp, 64)
  mut other := arena_over(bp, 64)
  mut v : u64 = 0
  alloc::with(amb) {
    v = dk(ptr(mut other))
  }
  v
}
## expect: reject "binds the allocator parameter `ar`, or the allocator is elided" "at line 12"
