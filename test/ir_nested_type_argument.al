## Epic #1992, #1994 — inside `make(T, …)` the call `reserve(…).expect("…")` leaves out `expect`'s type
## arguments, and its receiver's type `Result(Slot(T), i32)` applies a type to `T`. The instance `make[u64]`
## calls `expect[Slot(u64);i32]` (Functions §2.4), so the shared IR builds `make`, as it does `vec_in` of
## `alloc::vec`. `check_ir_took` pins the instances and `main`.
##
## Parent (x86_64): the same answer from the legacy emitter; `make` was refused at both types.
## expect: run 42
Pool := struct { used : usize, cap : usize }
Slot := fn(T : type) -> type { struct { idx : usize } }
Row := fn(T : type) -> type { struct { idx : usize, len : usize } }
reserve := fn(in out p : Pool, T : type, n : usize) -> Result(Slot(T), i32) {
  if p.used + n > p.cap { return Result(Slot(T), i32).Err(1) }
  at := p.used
  p.used = p.used + n
  Result(Slot(T), i32).Ok(Slot(T)(idx = at))
}
make := fn(T : type, p : ptr(mut Pool), n : usize) -> Row(T) {
  idx := reserve(deref(p), T, n * size(T)).expect("make: the pool is full").idx
  Row(T)(idx = idx, len = n)
}
main := fn() -> u64 {
  mut p := Pool(used = 2, cap = 64)
  a := make(u64, ptr(p), 2)
  b := make(u16, ptr(p), 6)
  c := make(u64, ptr(p), 1)
  u64(a.idx + b.idx + c.idx) - u64(a.len + b.len)
}
