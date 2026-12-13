## #2055 / Memory §4.5, MEM-17: `p + n` and `p - n` count bytes whatever the pointee is, so the shared
## IR builds them as `gep p, n, 1` for a `ptr(u64)`, a `ptr(u32)`, and a pointer whose pointee no
## declaration of the operand spells (a call result). `second` reads word 1 (40); `half` reads the high
## `u32` of the word 8589934597 = 2 * 2^32 + 5 (2, little-endian); `back` steps 16 forward and 8 back
## (40); `via_call` reads word 2 (2). Each result is bound through `unchecked bitcast(ptr(T), …)`, which
## is well-formed whether `p + n` is typed `usize` (the checker today, #529) or `ptr(T)` (MEM-17), and
## `main` reaches the arrays through their whole-array address, which every backend builds.
## expect: run 42
second := fn(pw : ptr(u64)) -> u64 { q : ptr(u64) = unchecked bitcast(ptr(u64), pw + 8); deref(q) }
half := fn(ph : ptr(u32)) -> u32 { q : ptr(u32) = unchecked bitcast(ptr(u32), ph + 4); deref(q) }
back := fn(pw : ptr(u64)) -> u64 {
  e : ptr(u64) = unchecked bitcast(ptr(u64), pw + 16)
  q : ptr(u64) = unchecked bitcast(ptr(u64), e - 8)
  deref(q)
}
id := fn(p : ptr(u64)) -> ptr(u64) { p }
via_call := fn(pw : ptr(u64)) -> u64 {
  q : ptr(u64) = unchecked bitcast(ptr(u64), id(pw) + 16)
  deref(q)
}
main := fn() -> u64 {
  w : [u64; 3] = [1, 40, 2]
  h : [u64; 1] = [8589934597]
  pw : ptr(u64) = unchecked bitcast(ptr(u64), ptr(w))
  ph : ptr(u32) = unchecked bitcast(ptr(u32), ptr(h))
  if half(ph) != 2 { return 1 }
  if back(pw) != 40 { return 2 }
  second(pw) + via_call(pw)
}
