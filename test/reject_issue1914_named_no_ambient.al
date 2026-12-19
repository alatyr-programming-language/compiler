## #1914 / Functions §5.5 step (4): a named call that does not name the allocator elides it, and with no
## `alloc::with` around the call and no allocator parameter in the caller nothing fills it: a compile
## error naming the allocator, located at the call.
dk := fn(ar : ptr(mut Arena), k : u64 = 7) -> u64 { k }
main := fn() -> u64 {
  dk(k = 42)
}
## expect: reject "leaves the allocator parameter `ar` unbound" "at line 6"
