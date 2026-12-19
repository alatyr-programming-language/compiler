## #1822 / #1913 / Functions §5.3, §5.5, FN-16: `dk(42)` can be read two ways. Written, 42 binds `ar` and
## `k` takes 7; elided, 42 binds `k` and `ar` is the ambient. Both readings bind every parameter and
## differ, so the call is ill-formed (FN-16), with or without an ambient allocator. The checker used to
## accept it and run 7.
dk := fn(ar : ptr(mut Arena), k : u64 = 7) -> u64 { k }
main := fn() -> u64 {
  r := dk(42)
  return r
}
## expect: reject "binds the allocator parameter `ar`, or the allocator is elided and a parameter with a default takes it" "at line 7"
