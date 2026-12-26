## #1994: an instance reads `ptr(mut T)` at the written argument, in a result, in a parameter and in a
## `bitcast`: `std`'s own `allocate` and `get` over a caller's buffer, and a generic that writes through one.
P := struct { x : u64, y : u64 }

put := fn(T : type, p : ptr(mut T), v : T) { deref(p) = v }
take := fn(T : type, addr : usize) -> T {
  p := unchecked bitcast(ptr(mut T), addr)
  deref(p)
}
second := fn(T : type, p : ptr(mut T)) -> ptr(mut T) { p }

in_arena := fn(ar : ptr(mut Arena)) -> u64 {
  r := base::alloc::allocate(deref(ar), i64, 16, 8)
  mut idx : usize = 0
  match r { Ok(h) => { idx = h.idx }; Err(e) => { return 100 } }
  aa := deref(ar)
  p := base::alloc::get(i64, aa, Handle(i64)(idx = idx))
  put(i64, p, 30)
  w := unchecked bitcast(usize, p)
  q : ptr(mut i64) = second(i64, p)
  deref(q) = deref(p) + 4
  u64(take(i64, w))
}
main := fn() -> u64 {
  mut words : [u64; 4] = [0, 0, 0, 0]
  buf := unchecked bitcast(ptr(mut bits8), ptr(mut words))
  mut ar := arena_over(buf, 32)
  a := in_arena(ptr(mut ar))
  b := in_arena(ptr(mut ar))
  c := in_arena(ptr(mut ar))
  ## the third request does not fit: 34 + 34 - 26, and 100 for the refusal
  if c != 100 { return 1 }
  a + b - 26
}
## expect: run 42
