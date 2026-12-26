## #2125 slice 3: a call that passes the hidden result pointer and also stack arguments is selected from
## the shared IR on x86_64, on both sides (FN-10, ABI appendix §3.2 and §4.1: under System V the result
## address is the first integer argument, so five arguments ride %rsi..%r9 and the sixth and later are
## pushed, the sixth at the lowest address, a pad word first when their count is odd). `s6`, `s7` and
## `s8` are IR-built callees with one, two and three stack arguments; `c1` and `main` IR-built callers;
## `l7` and `lc` hold a float local, which keeps them on the legacy emitter. So each direction is a
## call: IR to IR, IR to legacy, legacy to IR. Narrow and negative stack arguments are covered once.
W := struct { a : u64, b : u64, c : u64, d : u64, e : u64, f : u64, g : u64, h : u64, i : u64 }
## one stack argument (odd: a pad word)
s6 := fn(p : u64, q : u64, r : u64, s : u64, t : u64, u : u64) -> W {
  W(a = p, b = q, c = r, d = s, e = t, f = u, g = p + u, h = 2 * u, i = 7)
}
## two stack arguments, narrow: `u` a byte, `v` a negative 32-bit value
s7 := fn(p : u64, q : u64, r : u64, s : u64, t : u64, u : u8, v : i32) -> W {
  mut n : u64 = 0
  if v < 0 { n = u64(0 - v) }
  W(a = p, b = q, c = r, d = s, e = t, f = u64(u), g = n, h = u64(u) + n, i = 8)
}
## three stack arguments, each weighted so a shifted slot changes the sum
s8 := fn(p : u64, q : u64, r : u64, s : u64, t : u64, u : u64, v : u64, w : u64) -> W {
  W(a = p, b = q, c = r, d = s, e = t, f = u, g = v, h = w, i = u + 10 * v + 100 * w)
}
## legacy callee, two stack arguments
l7 := fn(p : u64, q : u64, r : u64, s : u64, t : u64, u : u64, v : u64) -> W {
  z : f64 = 1.0
  W(a = p, b = q, c = r, d = s, e = t, f = u, g = v, h = u + v, i = 9)
}
c1 := fn() -> u64 {
  x := s6(1, 2, 3, 4, 5, 6)
  if x.a != 1 or x.e != 5 or x.f != 6 or x.g != 7 or x.h != 12 or x.i != 7 { return 1 }
  y := s7(1, 2, 3, 4, 5, 200, 0 - 9)
  if y.a != 1 or y.e != 5 or y.f != 200 or y.g != 9 or y.h != 209 or y.i != 8 { return 2 }
  z := s8(1, 2, 3, 4, 5, 6, 7, 8)
  if z.e != 5 or z.f != 6 or z.g != 7 or z.h != 8 or z.i != 876 { return 3 }
  w := l7(1, 2, 3, 4, 5, 6, 7)
  if w.a != 1 or w.e != 5 or w.f != 6 or w.g != 7 or w.h != 13 or w.i != 9 { return 4 }
  ## a stack argument that is itself the field of such a call's result
  v := s8(1, 1, 1, 1, 1, x.f, y.g, z.h)
  if v.i != 6 + 90 + 800 { return 5 }
  0
}
## legacy caller, IR callees
lc := fn() -> u64 {
  z : f64 = 2.0
  x := s6(9, 8, 7, 6, 5, 4)
  if x.a != 9 or x.f != 4 or x.g != 13 or x.h != 8 { return 1 }
  y := s7(1, 1, 1, 1, 1, 255, 0 - 1)
  if y.f != 255 or y.g != 1 or y.h != 256 { return 2 }
  w := s8(0, 0, 0, 0, 0, 1, 2, 3)
  if w.f != 1 or w.g != 2 or w.h != 3 or w.i != 321 { return 3 }
  0
}
main := fn() -> u64 {
  r1 := c1()
  if r1 != 0 { return r1 }
  r2 := lc()
  if r2 != 0 { return 10 + r2 }
  42
}
## expect: run 42
## The `ir_cross` row in scripts/e2e.sh keeps the legacy side legacy once the shared IR builds a float local.
