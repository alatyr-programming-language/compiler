## Issue #2336 / Functions §1.4 (FN-7) — a call that writes a module path is not moved to another module by its
## receiver: `alloc::deque::free` takes a `Deque(T)`, so with a `Vec(u64)` no function matches. At `055566b6`
## it ran `alloc::vec::free` and exited 42.
##
## Parent 3e5830a7 (x86_64): the build failed with "undefined reference to `alloc__vec__free__u64'".
main := fn() -> u64 {
  mut m := std::os::arena(65536).expect("arena")
  mut ar := m.region()
  mut v := alloc::vec::new(u64, ptr(ar))
  mut d := alloc::deque::deque(u64, ptr(ar), 4)
  g := d.free()
  f := alloc::deque::free(v)
  return 42
}
## expect: reject "the function this call names takes a value of another type as its first argument"
