## e2e / #1856 — `unchecked deref(p)` yields the inner value (Grammar §3.7), the whole pointee (Memory
## §4.3): a struct declared and assigned from it, and a fixed array.
S := struct { a : u64, b : u64 }
decl := fn(h : usize) -> u64 {
  p : ptr(S) = unchecked bitcast(ptr(S), h)
  s : S = unchecked deref(p)
  s.a + s.b
}
again := fn(h : usize) -> u64 {
  p : ptr(S) = unchecked bitcast(ptr(S), h)
  mut s : S = S(a = 0, b = 0)
  s = unchecked deref(p)
  s.a + s.b
}
arr_ := fn(h : usize) -> u64 {
  p : ptr([u64; 2]) = unchecked bitcast(ptr([u64; 2]), h)
  v : [u64; 2] = unchecked deref(p)
  v[0] + v[1]
}
main := fn() -> u64 {
  mut arr : [u64; 2] = [40, 2]
  h := unchecked bitcast(usize, ptr(arr))
  if decl(h) != 42 { return 1 }
  if again(h) != 42 { return 2 }
  arr_(h)
}
## expect: run 42
