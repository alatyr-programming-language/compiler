## #1992: a `@packed` struct that holds a struct (Types §8): the child lies at the byte its parent gives it,
## aligned or not, and is read, written, replaced and copied there; its neighbours keep their values. The
## legacy x86_64 emitter refuses a child at an unaligned byte.
In1 := @packed struct { a : u8, b : u16 }
Mid1 := @packed struct { p : In1, q : u8, r : In1 }
Out1 := @packed struct { t : u8, m : Mid1, e : u32 }
part1 := fn() -> u64 {
  mut o := Out1(t = 1, m = Mid1(p = In1(a = 2, b = 300), q = 4, r = In1(a = 5, b = 600)), e = 70000)
  if size(Out1) != 12 { return 1 }
  if o.m.p.b != 300 or o.m.r.b != 600 or o.m.r.a != 5 or o.m.q != 4 or o.e != 70000 or o.t != 1 { return 2 }
  o.m.r.b = 65535
  if o.e != 70000 or o.m.r.a != 5 or o.m.r.b != 65535 { return 3 }
  o.m.p = In1(a = 9, b = 1000)
  if o.t != 1 or o.m.p.a != 9 or o.m.p.b != 1000 or o.m.q != 4 { return 4 }
  c := o.m
  if c.q != 4 or c.r.b != 65535 { return 5 }
  o.m.r = c.p
  if o.m.r.a != 9 or o.m.r.b != 1000 or o.e != 70000 { return 6 }
  42
}
W2 := struct { x : u64, y : i64 }
Out2 := @packed struct { t : u8, w : W2, e : u16 }
sum := fn(w : W2) -> u64 { w.x + u64(w.y) }
part2 := fn() -> u64 {
  mut o := Out2(t = 200, w = W2(x = 30, y = 5), e = 7)
  if size(Out2) != 19 { return 1 }
  if o.w.x != 30 or o.w.y != 5 or o.e != 7 or o.t != 200 { return 2 }
  o.w.y = -1
  if o.w.y >= 0 or o.e != 7 { return 3 }
  o.w = W2(x = 35, y = 7)
  if o.e != 7 or o.t != 200 { return 4 }
  sum(o.w)
}
Al3 := @packed struct { a : u8, @align(4) b : u32, c : u8 }
Q3 := @packed struct { h : u8, l : Al3, z : u8 }
part3 := fn() -> u64 {
  if size(Al3) != 12 or align(Al3) != 4 { return 1 }
  if size(Q3) != 14 { return 2 }
  q := Q3(h = 1, l = Al3(a = 2, b = 3000000000, c = 4), z = 5)
  if q.h != 1 or q.l.a != 2 or q.l.b != 3000000000 or q.l.c != 4 or q.z != 5 { return 3 }
  42
}
In4 := @packed struct { a : u8, b : i16 }
Out4 := @packed struct { t : u8, @endian(big) v : u32, n : In4 }
f := fn(x : u8) -> i64 { o := Out4(t = x, v = 0x01020304, n = In4(a = x, b = -2)); if o.v != 0x01020304 { return 0 }; i64(o.n.b) + i64(o.n.a) }
part4 := fn() -> u64 { if f(3) != 1 { return 1 }; p := Out4(t = 1, v = 2, n = In4(a = 3, b = 4)); i := p.n; if i.b != 4 { return 2 }; 42 }
main := fn() -> u64 {
  if part1() != 42 { return 1 }
  if part2() != 42 { return 2 }
  if part3() != 42 { return 3 }
  if part4() != 42 { return 4 }
  42
}
## expect: run 42
