## Issue #2336 / Functions §1.4 (FN-7), Modules §3 — a program's own generic over any type keeps a bare call and
## a method call of its name, beside the `free` and `vlen` that `alloc::vec` declares for the receiver's own
## type: `T` is inferred as `Vec(u64)` (Comptime §3.3). `vlen` answers a struct here and a count there.
##
## Parent 3e5830a7 (x86_64): exit 28, `alloc::vec`'s `free` and `vlen` ran.
Vec := alloc::vec::Vec
Two := struct { a : u64, b : u64 }
free := fn(T : type, x : T) -> u64 { return 7 }
vlen := fn(T : type, x : T) -> Two { return Two(a = 10, b = 11) }
bare := fn(v : Vec(u64)) -> u64 { return free(v) }
method := fn(v : Vec(u64)) -> u64 { return v.free() }
pair := fn(v : Vec(u64)) -> u64 {
  t := vlen(v)
  return t.a + t.b
}
main := fn() -> u64 {
  mut m := std::os::arena(65536).expect("arena")
  mut ar := m.region()
  v := alloc::vec::new(u64, ptr(ar))
  return bare(v) + method(v) + pair(v) + 7
}
## expect: run 42
