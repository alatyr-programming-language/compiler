## Issue #2336 / Functions §1.4 (FN-7) — a method call reaches the function of its receiver's type, also
## when the receiver is a local that a generic call returned and another module declares a generic of
## the same name after the right one: `alloc::deque`, `alloc::vec` and `base::alloc` each declare `free`.
##
## Parent e2e1f620 (x86_64): the build failed with "undefined reference to `alloc__vec__free__u64'".
vec := alloc::vec
deque := alloc::deque
main := fn() -> u64 {
  mut m := std::os::arena(65536).expect("arena")
  mut ar := m.region()
  mut v := vec::new(u64, ptr(ar))
  x := v.push(40)
  mut d := deque::deque(u64, ptr(ar), 4)
  y := d.push_back(2)
  n := vec::at(u64, ptr(v), 0) + deque::dq_len(u64, ptr(d))
  f := v.free()
  g := d.free()
  h := base::alloc::allocate(ar, u8, 8, 8)
  return n + 1
}
## expect: run 42
