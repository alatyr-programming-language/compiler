## e2e / #1855 — a whole fixed array read through a pointer as the value of an `if` or `match` arm: the
## value is the taken arm's (Control Flow §4, §5), all of its elements (Memory §4.3, Types §6.4).
again := fn(h : usize) -> u64 {
  p : ptr([u64; 2]) = unchecked bitcast(ptr([u64; 2]), h)
  mut v : [u64; 2] = [0, 0]
  v = if h != 0 { deref(p) } else { [1, 1] }
  v[0] + v[1]
}
decl := fn(h : usize) -> u64 {
  p : ptr([u64; 2]) = unchecked bitcast(ptr([u64; 2]), h)
  v : [u64; 2] = if h == 0 { [1, 1] } else { deref(p) }
  v[0] + v[1]
}
arm := fn(h : usize, o : Option(u64)) -> u64 {
  p : ptr([u64; 2]) = unchecked bitcast(ptr([u64; 2]), h)
  v : [u64; 2] = match o { Some(x) => deref(p); None => [3, 4] }
  v[0] + v[1]
}
main := fn() -> u64 {
  mut arr : [u64; 2] = [40, 2]
  h := unchecked bitcast(usize, ptr(arr))
  if again(h) != 42 { return 1 }
  if decl(h) != 42 { return 2 }
  if arm(h, Option(u64).None) != 7 { return 3 }
  arm(h, Option(u64).Some(0))
}
## expect: run 42
