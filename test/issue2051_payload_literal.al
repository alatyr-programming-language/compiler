## #2051 / Grammar §3.5, Control Flow §5.2–§5.4 — a literal sub-pattern inside a variant payload is a test:
## `Some(1)` takes only a payload equal to 1. It used to bind a name `1` and take every `Some`. Each
## function answers a distinct weight per arm, so a wrong arm moves the sum.
## expect: run 42
Shape := enum { Pair(u64, u64), One(i64), Flag(bool), Ch(char), Empty }
pick := fn(o : Option(u64)) -> u64 {
  match o { Some(1) => 10; Some(2) => 20; Some(v) => v; None => 0 }
}
early := fn(o : Option(u64)) -> u64 {
  match o { Some(1) => { return 1 }; _ => { return 7 } }
}
wildmid := fn(o : Option(u64)) -> u64 {
  mut r : u64 = 0
  match o { Some(5) => { r = 5 }; None => { r = 3 }; _ => { r = 9 } }
  r
}
shape := fn(s : Shape) -> u64 {
  match s {
    Pair(1, 2) => 1
    Pair(1, b) => b
    Pair(_, 7) => 2
    One(-3) => 3
    One(0..10) => 4
    One(10..=20) => 5
    Flag(true) => 6
    Flag(false) => 7
    Ch('x') => 8
    Empty => 9
    _ => 11
  }
}
either := fn(o : Option(u64)) -> u64 {
  match o { Some(1) | Some(3) => 1; None => 2; _ => 4 }
}
bad := fn(got : u64, want : u64) -> u64 { if got == want { 0 } else { 1 } }
main := fn() -> u64 {
  mut e : u64 = 0
  e += bad(pick(Option(u64).Some(1)), 10) + bad(pick(Option(u64).Some(2)), 20) + bad(pick(Option(u64).Some(5)), 5) + bad(pick(Option(u64).None), 0)
  e += bad(early(Option(u64).Some(1)), 1) + bad(early(Option(u64).Some(2)), 7) + bad(early(Option(u64).None), 7)
  e += bad(wildmid(Option(u64).Some(5)), 5) + bad(wildmid(Option(u64).Some(6)), 9) + bad(wildmid(Option(u64).None), 3)
  e += bad(shape(Shape.Pair(1, 2)), 1) + bad(shape(Shape.Pair(1, 30)), 30)
  e += bad(shape(Shape.Pair(4, 7)), 2) + bad(shape(Shape.Pair(4, 8)), 11)
  e += bad(shape(Shape.One(-3)), 3) + bad(shape(Shape.One(0)), 4) + bad(shape(Shape.One(9)), 4)
  e += bad(shape(Shape.One(10)), 5) + bad(shape(Shape.One(20)), 5) + bad(shape(Shape.One(21)), 11)
  e += bad(shape(Shape.One(-4)), 11) + bad(shape(Shape.Flag(true)), 6) + bad(shape(Shape.Flag(false)), 7)
  e += bad(shape(Shape.Ch('x')), 8) + bad(shape(Shape.Ch('y')), 11) + bad(shape(Shape.Empty), 9)
  e += bad(either(Option(u64).Some(1)), 1) + bad(either(Option(u64).Some(3)), 1) + bad(either(Option(u64).Some(2)), 4) + bad(either(Option(u64).None), 2)
  42 + e
}
