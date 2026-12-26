## #2192: an enum result of eight words or more crosses between IR-built and legacy-emitted functions on
## x86_64 through legacy's hidden result pointer, as a struct's does (#1813): the tag at word 0, the
## payload after it. `Option(P)` is exactly eight words, the first width past the result registers; `E`
## is eleven. `lmk`, `lwide` and `lrd` hold a float local, which keeps them on the legacy emitter, so
## each direction is called: IR to IR, IR to legacy, legacy to IR.
P := struct { a : u64, b : u64, c : u64, d : u64, e : u64, f : u64, g : u64 }
E := enum { Many(u64, u64, u64, u64, u64, u64, u64, u64, u64, u64), One(u64), Nil }

mk := fn(v : u64) -> Option(P) {
  if v == 0 { return Option(P).None }
  Option(P).Some(P(a = v, b = v + 1, c = v + 2, d = v + 3, e = v + 4, f = v + 5, g = v + 6))
}
## six arguments: one more than the hidden pointer leaves registers for
wide := fn(k : u64, p : u64, q : u64, r : u64, s : u64, t : u64) -> E {
  if k == 0 { return E.Nil }
  if k == 1 { return E.One(t) }
  E.Many(p, q, r, s, t, p + q, q + r, r + s, s + t, k)
}
fwd := fn(v : u64) -> Option(P) { mk(v + 100) }
lmk := fn(v : u64) -> Option(P) {
  z : f64 = 1.0
  if v == 0 { return Option(P).None }
  Option(P).Some(P(a = v, b = 20, c = 30, d = 40, e = 50, f = 60, g = v + 70))
}
lwide := fn(k : u64) -> E {
  z : f64 = 1.0
  if k == 0 { return E.Nil }
  if k == 1 { return E.One(11) }
  E.Many(1, 2, 3, 4, 5, 6, 7, 8, 9, k)
}
sum := fn(o : Option(P)) -> u64 {
  match o { Some(p) => p.a + p.d + p.g; None => 7 }
}
esum := fn(e : E) -> u64 {
  match e { Many(a, b, c, d, f, g, h, i, j, k) => a + f + 10 * j + 100 * k; One(x) => x; Nil => 3 }
}
rd := fn() -> u64 {
  a := lmk(5)
  if sum(a) != 120 { return 1 }
  b := lmk(0)
  if sum(b) != 7 { return 2 }
  c := mk(1)
  if sum(c) != 12 { return 3 }
  d := fwd(1)
  if sum(d) != 312 { return 4 }
  e := lwide(2)
  if esum(e) != 296 { return 5 }
  f := lwide(1)
  if esum(f) != 11 { return 6 }
  g := wide(4, 1, 2, 3, 4, 5)
  if esum(g) != 496 { return 7 }
  h := wide(0, 1, 2, 3, 4, 5)
  if esum(h) != 3 { return 8 }
  0
}
lrd := fn() -> u64 {
  z : f64 = 2.0
  a := mk(1)
  if sum(a) != 12 { return 1 }
  b := mk(0)
  if sum(b) != 7 { return 2 }
  c := fwd(2)
  if sum(c) != 315 { return 3 }
  d := wide(4, 1, 2, 3, 4, 5)
  if esum(d) != 496 { return 4 }
  e := wide(1, 1, 2, 3, 4, 5)
  if esum(e) != 5 { return 5 }
  0
}
main := fn() -> u64 {
  r1 := rd()
  if r1 != 0 { return r1 }
  r2 := lrd()
  if r2 != 0 { return 10 + r2 }
  42
}
## expect: run 42
## The `ir_cross` row in scripts/e2e.sh keeps the legacy side legacy once the shared IR builds a float local.
