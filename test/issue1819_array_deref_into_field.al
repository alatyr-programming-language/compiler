## e2e / #1819 — a whole fixed array read through a pointer (Memory §4.3) into a struct field, by a field
## store and by a struct literal, and as an array argument: every element arrives (Types §6.4).
S := struct { n : u64, a : [u64; 3] }
sum := fn(a : [u64; 3]) -> u64 { a[0] + a[1] + a[2] }
store := fn(h : usize) -> u64 {
  p : ptr([u64; 3]) = unchecked bitcast(ptr([u64; 3]), h)
  mut s : S = S(n = 7, a = [0, 0, 0])
  s.a = deref(p)
  if s.n != 7 { return 0 }
  s.a[0] + s.a[1] + s.a[2]
}
lit := fn(h : usize) -> u64 {
  p : ptr([u64; 3]) = unchecked bitcast(ptr([u64; 3]), h)
  s := S(n = 7, a = deref(p))
  if s.n != 7 { return 0 }
  s.a[0] + s.a[1] + s.a[2]
}
arg := fn(h : usize) -> u64 {
  p : ptr([u64; 3]) = unchecked bitcast(ptr([u64; 3]), h)
  sum(deref(p))
}
main := fn() -> u64 {
  mut arr : [u64; 3] = [20, 2, 20]
  h := unchecked bitcast(usize, ptr(arr))
  if store(h) != 42 { return 1 }
  if lit(h) != 42 { return 2 }
  arg(h)
}
## expect: run 42
