## #1992, docs/ir.md §7.2 slice 8: an `f64` in memory, in functions the shared IR builds on x86_64: struct
## fields, enum payloads, array and slice elements, addressed locals, by-reference parameters, pointers.
## Each check returns its own code; 42 when all hold.
P := struct { x : f64, y : f64 }
Mixed := struct { tag : u8, v : f64, n : u32 }
Nest := struct { p : P, k : u64, q : P }
Shape := enum { Circle(f64), Rect(P), Empty }
Metre := brand(f64)
Road := struct { len : Metre, id : u64 }

mk := fn(a : f64, b : f64) -> P { P(x = a, y = b) }
dot := fn(a : P, b : P) -> f64 { a.x * b.x + a.y * b.y }
area := fn(s : Shape) -> f64 {
  match s {
    Shape.Circle(r) => { r * r * 3.0 }
    Shape.Rect(p) => { p.x * p.y }
    Shape.Empty => { 0.0 }
  }
}
sum := fn(xs : Slice(f64)) -> f64 {
  mut t : f64 = 0.0
  for x in xs { t = t + x }
  t
}
sum3 := fn(xs : [f64; 3]) -> f64 { xs[0] + xs[1] * 2.0 + xs[2] * 4.0 }
split := fn(v : f64, out lo : f64, in out acc : f64) {
  lo = v / 2.0
  acc = acc + v
}
through := fn(p : ptr(mut f64)) -> f64 {
  old := deref(p)
  deref(p) = old * 2.0
  old
}
half := fn(x : f64) -> Option(f64) {
  if x == 0.0 { return Option(f64).None }
  Option(f64).Some(x / 2.0)
}

main := fn() -> u64 {
  p := mk(1.5, 0.0 - 2.0)
  if p.x != 1.5 or p.y != 0.0 - 2.0 { return 1 }
  if dot(p, mk(2.0, 0.5)) != 2.0 { return 2 }
  mut m := Mixed(tag = 7, v = 0.1, n = 9)
  m.v = m.v + 0.2
  ## 0.1 + 0.2 in binary64, one unit above 0.3.
  if bitcast(u64, m.v) != 4599075939470750516 or m.tag != 7 or m.n != 9 { return 3 }
  mut w := Nest(p = p, k = 5, q = mk(8.0, 16.0))
  w.q.y = w.p.x
  if w.q.x != 8.0 or w.q.y != 1.5 or w.k != 5 { return 4 }
  if area(Shape.Circle(2.0)) != 12.0 or area(Shape.Rect(mk(3.0, 0.5))) != 1.5 { return 5 }
  if area(Shape.Empty) != 0.0 { return 6 }
  mut a : [f64; 3] = [1.0, 2.0, 4.0]
  mut i : usize = 0
  while i < 3 {
    a[i] = a[i] * 0.5
    i = i + 1
  }
  if sum3(a) != 10.5 { return 7 }
  if sum(a[0..3]) != 3.5 or sum(a[1..2]) != 1.0 { return 8 }
  mut lo : f64 = 0.0
  mut acc : f64 = 1.0
  split(5.0, lo, acc)
  if lo != 2.5 or acc != 6.0 { return 9 }
  mut c : f64 = 1.25
  if through(ptr(mut c)) != 1.25 or c != 2.5 { return 10 }
  match half(3.0) {
    Option.Some(v) => { if v != 1.5 { return 11 } }
    Option.None => { return 12 }
  }
  match half(0.0) {
    Option.Some(v) => { return 13 }
    Option.None => {}
  }
  ## A signed zero and a NaN keep their bits in memory.
  z := mk(-0.0, bitcast(f64, u64(9221120237041090561)))
  if bitcast(u64, z.x) != 9223372036854775808 or bitcast(u64, z.y) != 9221120237041090561 { return 14 }
  if z.y == z.y { return 15 }
  r := Road(len = Metre(2.5), id = 3)
  if f64(r.len) != 2.5 or r.id != 3 { return 16 }
  42
}
## expect(x86_64): run 42
