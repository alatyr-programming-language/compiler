## Epic #1992, #1994 — `v.at(0)` names no type argument: `at(T, v : ptr(Vec(T)), i) -> T` binds `T` from the
## receiver, a `Vec(u32)` passed by its address (Functions §1.4). Sema records the result's type, so the shared
## IR builds arithmetic, a comparison and a local over such a call. `first` is the same with a struct of this file.
## `check_ir_took` pins `main` and `sum`.
##
## Parent c78253c0 (x86_64): the same answer from the legacy emitter; both functions were refused.
## expect: run 42
Box := fn(T : type) -> type { struct { a : T, b : T } }
first := fn(T : type, p : ptr(Box(T))) -> T { p.a }
sum := fn(b : Box(u64)) -> u64 {
  x := b.first()
  x + b.first()
}
main := fn() -> u64 {
  mut m := std::os::arena(65536).expect("arena")
  mut ar := m.region()
  mut v := alloc::vec::new(u32, ptr(ar))
  r := v.push(30).expect("push")
  if v.at(0) != 30 { return 1 }
  x := v.at(0)
  u64(v.at(0) + 2) + u64(x) - 30 + sum(Box(u64)(a = 5, b = 1))
}
