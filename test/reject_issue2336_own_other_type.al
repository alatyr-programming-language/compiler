## Issue #2336 / Functions §1.4 — the program's own `vlen` takes a `Bag(T)`, so a call with a `Vec(u64)` is an
## error, not a call of `alloc::vec::vlen`.
##
## Parent e120af55 (x86_64): built, and ran `alloc::vec::vlen`.
Bag := fn(T : type) -> type { struct { a : T, b : T } }
vlen := fn(T : type, x : Bag(T)) -> u64 { return 5 }
count := fn(v : alloc::vec::Vec(u64)) -> u64 { return u64(vlen(v)) }
main := fn() -> u64 {
  mut m := std::os::arena(65536).expect("arena")
  mut ar := m.region()
  mut v := alloc::vec::new(u64, ptr(ar))
  return count(v) + 42
}
## expect: reject "the function this call names takes a value of another type as its first argument"
