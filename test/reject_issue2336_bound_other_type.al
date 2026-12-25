## Issue #2336 / Declarations §6.1, Functions §1.4 — an import binds the bare name to one function, and the
## receiver does not move the call to another module's: `alloc::deque::free` takes a `Deque(T)`, not a
## `Vec(u64)`, here a parameter.
##
## Parent e120af55 (x86_64): built, and ran `alloc::vec::free`.
free := alloc::deque::free
drop_all := fn(in out v : alloc::vec::Vec(u64)) { free(v) }
main := fn() -> u64 {
  mut m := std::os::arena(65536).expect("arena")
  mut ar := m.region()
  mut v := alloc::vec::new(u64, ptr(ar))
  drop_all(v)
  return 42
}
## expect: reject "the function this call names takes a value of another type as its first argument"
