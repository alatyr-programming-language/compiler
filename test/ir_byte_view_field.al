## Epic #1992 — a struct with a field that is a view of bytes, made and read on both sides of a call: every
## reader steps the run by the byte (Types §6.4), whichever emitter built the struct. `rd_a` and `mk_a` hold an
## atomic operation, which the shared IR does not build.
## expect(x86_64): run 42
R := struct { v : Slice(u8), n : usize }
mut HELD : u64 = 0
sum := fn(v : Slice(u8)) -> usize {
  mut s : usize = 0
  mut i : usize = 0
  while i < v.len { s = s + usize(v[i]); i = i + 1 }
  s
}
rd := fn(p : R) -> usize {
  q := p.v[1..3]
  mut s : usize = 0
  mut i : usize = 0
  while i < p.v.len { s = s + usize(p.v[i]); i = i + 1 }
  if usize(q[0]) + usize(q[1]) + 10 != s or sum(p.v) != s { return 0 }
  s + p.n
}
rd_a := fn(p : R) -> usize {
  z := atomic::fetch_add(ptr(mut HELD), 1, Ordering.seq_cst)
  q := p.v[1..3]
  mut s : usize = 0
  mut i : usize = 0
  while i < p.v.len { s = s + usize(p.v[i]); i = i + 1 }
  if usize(q[0]) + usize(q[1]) + 10 != s or sum(p.v) != s { return 0 }
  s + p.n
}
mk := fn(n : usize) -> usize {
  a : [u8; 3] = [10, 7, 25]
  r := R(v = a[0..3], n = n)
  rd(r) + rd_a(r)
}
mk_a := fn(n : usize) -> usize {
  z := atomic::fetch_add(ptr(mut HELD), 1, Ordering.seq_cst)
  a : [u8; 3] = [10, 7, 25]
  r := R(v = a[0..3], n = n)
  rd(r) + rd_a(r)
}
main := fn() -> i32 {
  if mk(1) != 86 { return 1 }
  if mk_a(2) != 88 { return 2 }
  42
}
