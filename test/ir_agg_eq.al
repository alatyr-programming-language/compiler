## #1992 (Stdlib appendix §2.6, STD-4): `==` and `!=` of two structs or two enums are built in the shared
## IR: field by field, an enum by its variant and then that variant's payload, a `str` by content.
P := struct { x : u64, y : u64 }
Q := struct { a : P, s : i32, f : bool }
Tag := enum { Red, Green, Blue }
Pay := enum { None1, One(u64), Other(u64) }

structs := fn(p : P, q : P) -> bool { p == q }
nested := fn() -> u64 {
  a := Q(a = P(x = 1, y = 2), s = i32(0 - 5), f = true)
  mut b := a
  mut t : u64 = 0
  if a == b { t += 1 }
  b.a.y = 3
  if a != b { t += 2 }
  b.a.y = 2
  b.f = false
  if a != b { t += 4 }
  b.f = true
  b.s = i32(5)
  if a == b { t += 100 }
  t
}
tags := fn(t : Tag) -> u64 {
  if t == Tag.Red { return 1 }
  if Tag.Green == t { return 2 }
  if t != Tag.Blue { return 100 }
  3
}
payload := fn(a : Pay, b : Pay) -> bool { a == b }
## A payload left by another variant never decides.
stale := fn() -> bool {
  mut a := Pay.One(7)
  a = Pay.None1
  a == Pay.None1
}
mut SEEN : u64 = 0
mk := fn(x : u64) -> P { SEEN = SEEN * 10 + x ; P(x = x, y = x) }
## Each operand is evaluated once, left to right.
order := fn() -> u64 {
  if mk(1) == mk(2) { return 0 }
  SEEN
}
main := fn() -> u64 {
  if not structs(P(x = 1, y = 2), P(x = 1, y = 2)) or structs(P(x = 1, y = 2), P(x = 1, y = 3)) { return 1 }
  if nested() != 7 { return 2 }
  if tags(Tag.Red) * 100 + tags(Tag.Green) * 10 + tags(Tag.Blue) != 123 { return 4 }
  if not payload(Pay.One(5), Pay.One(5)) or payload(Pay.One(5), Pay.One(6)) or payload(Pay.One(5), Pay.Other(5)) { return 5 }
  if not stale() { return 8 }
  if order() != 12 { return 11 }
  42
}
## expect: run 42
