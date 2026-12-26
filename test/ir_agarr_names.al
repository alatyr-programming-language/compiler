## #1992: an unannotated array literal whose elements are names of struct or enum locals and parameters is
## built by the shared IR: every element is a copy (Types §6.4), so a later write to the name is not seen.
E := enum { None0, One(u64), Two(u64, u64) }
P := struct { a : u64, b : u64 }
val := fn(e : E) -> u64 { match e { None0 => { 1 }; One(x) => { x }; Two(x, y) => { x * 10 + y } } }
locals := fn() -> u64 {
  mut e := E.One(5)
  xs := [e, E.Two(2, 3), e]
  e = E.None0
  val(xs[0]) * 100 + val(xs[1]) + val(xs[2]) + val(e)
}
params := fn(p : P, e : E) -> u64 {
  ps := [p, P(a = 7, b = 8), p]
  es := [e, e]
  ps[0].a + ps[1].b * 10 + ps[2].b * 100 + val(es[1])
}
shadow := fn(p : P) -> u64 {
  mut r : u64 = 0
  for i in 0..2 {
    p := E.One(4)
    xs := [E.None0, p]
    r = r * 10 + val(xs[1]) + val(xs[0])
  }
  ps := [p]
  r * 10 + ps[0].b
}
main := fn() -> u64 {
  if locals() != 529 { return 1 }
  if params(P(a = 1, b = 2), E.Two(1, 1)) != 292 { return 2 }
  if shadow(P(a = 3, b = 6)) != 556 { return 3 }
  42
}
## expect: run 42
