## Epic #1992 — the pointer word of a view of bytes that is a struct field, read, stored and handed on: `str_at` of
## it is the string of its bytes (Appendix Stdlib, `str_at`), and its elements lie one byte apart (Types §6.4).
## expect(x86_64): run 42
R := struct { v : Slice(u8), n : u64 }
I := struct { v : Slice(i8), n : u64 }
wl := fn(s : str) -> u64 { u64(s.len) }
at := fn(p : ptr(u8)) -> u64 { u64(deref(p)) }
len := fn(p : R) -> u64 { w := unchecked str_at(p.v.ptr, p.v.len); u64(w.len) }
eq := fn(p : R) -> bool { w := unchecked str_at(p.v.ptr, p.v.len); w == "ABCD" }
arg := fn(p : R) -> u64 { w : str = unchecked str_at(p.v.ptr, p.v.len); wl(w) }
via := fn(p : ptr(R)) -> u64 { w := unchecked str_at(p.v.ptr, p.v.len); u64(w.len) + at(p.v.ptr) }
neg := fn(p : R) -> i32 { 0 - i32(deref(p.v.ptr)) }
low := fn(p : I) -> i32 { i32(deref(p.v.ptr)) + i32(p.v.len) }
cut := fn(in out p : R) -> u64 {
  p.v.ptr = unchecked (p.v.ptr + 1)
  p.v.len = 2
  u64(deref(p.v.ptr)) + u64(p.v[1])
}
main := fn() -> i32 {
  a : [u8; 4] = [65, 66, 67, 68]
  b : [i8; 4] = [-5, 6, 7, 8]
  mut r := R(v = a[0..4], n = 6)
  if len(r) != 4 { return 1 }
  if not eq(r) { return 2 }
  if arg(r) != 4 { return 3 }
  if via(ptr(r)) != 69 { return 4 }
  if neg(r) != -65 { return 5 }
  if low(I(v = b[0..4], n = 1)) != -1 { return 6 }
  if cut(r) != 133 { return 7 }
  if r.v.len != 2 or r.v[0] != 66 { return 8 }
  42
}
