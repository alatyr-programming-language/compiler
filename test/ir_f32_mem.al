## #1992, docs/ir.md §7.2 slice 8: an `f32` in memory, in functions the shared IR builds on x86_64. It is the
## single itself, four bytes (Types §6.1, §6.4): struct fields, two of them sharing a word, enum payloads, array
## and slice elements, addressed locals, by-reference parameters, pointers. Each check returns its own code; 42
## when all hold.
V := struct { x : f32, y : f32 }
Mixed := struct { v : f32, n : u64 }
Shape := enum { Circle(f32), Line(f32, f32), Empty }
Metre := brand(f32)
Road := struct { len : Metre, id : u64 }

pair := fn(a : f32, b : f32) -> f32 {
  mut v := V(x = a, y = b)
  v.x = v.x + v.y
  w := v
  w.x * w.y
}
mk := fn(a : f32, n : u64) -> Mixed { Mixed(v = a, n = n) }
grow := fn(m : Mixed) -> Mixed { Mixed(v = m.v * 2.0, n = m.n + 1) }
area := fn(s : Shape) -> f32 {
  match s {
    Shape.Circle(r) => { r * r * 3.0 }
    Shape.Line(a, b) => { a - b }
    Shape.Empty => { 0.0 }
  }
}
sum := fn(xs : Slice(f32)) -> f32 {
  mut t : f32 = 0.0
  for x in xs { t = t + x }
  t
}
split := fn(v : f32, out lo : f32, in out acc : f32) {
  lo = v / 2.0
  acc = acc + v
}
through := fn(p : ptr(mut f32)) -> f32 {
  old := deref(p)
  deref(p) = old * 2.0
  old
}
okd := fn(k : u64) -> Result(f32, u64) {
  if k == 1 { return Result(f32, u64).Err(k) }
  Result(f32, u64).Ok(1.5)
}
half := fn(x : f32) -> Option(f32) {
  if x == 0.0 { return Option(f32).None }
  Option(f32).Some(x / 2.0)
}

main := fn() -> u64 {
  if pair(1.5, 0.5) != 1.0 { return 1 }
  m := grow(mk(0.75, 6))
  if m.v != 1.5 or m.n != 7 { return 2 }
  if area(Shape.Circle(2.0)) != 12.0 or area(Shape.Line(3.0, 0.5)) != 2.5 { return 3 }
  if area(Shape.Empty) != 0.0 { return 4 }
  mut a : [f32; 4] = [1.0, 2.0, 4.0, 8.0]
  mut i : usize = 0
  while i < 4 {
    a[i] = a[i] * 0.5
    i = i + 1
  }
  if a[0] != 0.5 or a[3] != 4.0 { return 5 }
  if sum(a[0..4]) != 7.5 or sum(a[1..3]) != 3.0 { return 6 }
  mut lo : f32 = 0.0
  mut acc : f32 = 1.0
  split(5.0, lo, acc)
  if lo != 2.5 or acc != 6.0 { return 7 }
  mut c : f32 = 1.25
  if through(ptr(mut c)) != 1.25 or c != 2.5 { return 8 }
  match half(3.0) {
    Option.Some(v) => { if v != 1.5 { return 9 } }
    Option.None => { return 10 }
  }
  match half(0.0) {
    Option.Some(v) => { return 11 }
    Option.None => {}
  }
  ## Rounded once, at binary32: 0.1 + 0.2 is the single nearest 0.3.
  mut s := mk(0.1, 0)
  s.v = s.v + 0.2
  if bitcast(u32, s.v) != 1050253722 { return 12 }
  ## A signed zero and a NaN keep their bits.
  z := mk(-0.0, 0)
  if bitcast(u32, z.v) != 2147483648 { return 13 }
  q := mk(bitcast(f32, u32(2143289345)), 0)
  if bitcast(u32, q.v) != 2143289345 or q.v == q.v { return 14 }
  r := Road(len = Metre(2.5), id = 3)
  if f32(r.len) != 2.5 or r.id != 3 { return 15 }
  ## A literal takes the type its payload has at the type argument.
  o : Option(f32) = Option(f32).Some(-2.5)
  match o {
    Option.Some(v) => { if v != -2.5 { return 16 } }
    Option.None => { return 17 }
  }
  match okd(0) {
    Result.Ok(v) => { if bitcast(u32, v) != 1069547520 { return 18 } }
    Result.Err(x) => { return 19 }
  }
  42
}
## expect(x86_64): run 42
