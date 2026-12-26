## #1963: a struct RESULT with a niche-folded `Option(ptr(u64))` field — one pointer word, `None` the null
## word (Types §6.2, Memory §4.2) — first, in the middle, and inside a nested struct, crossing between
## IR-built and legacy-emitted functions in both directions. `mk`, `mkn`, `mkq` and `rd` are built from
## the shared IR; `lmk`, `lmkq` and `lrd` hold a float local, which keeps them on the legacy emitter.
S := struct { a : u64, o : Option(ptr(u64)), c : u64 }
F := struct { p : Option(ptr(u64)), tag : u64 }
Q := struct { f : F, t : u64 }
mk := fn(x : ptr(u64), v : u64) -> S { S(a = v, o = Option(ptr(u64)).Some(x), c = v + 1) }
mkn := fn(v : u64) -> F { F(p = Option(ptr(u64)).None, tag = v) }
mkq := fn(x : ptr(u64)) -> Q {
  mut q := Q(f = F(p = Option(ptr(u64)).None, tag = 5), t = 6)
  q.f.p = Option(ptr(u64)).Some(x)
  q
}
lmk := fn(x : ptr(u64), v : u64) -> S {
  z : f64 = 1.0
  S(a = v, o = Option(ptr(u64)).Some(x), c = v + 2)
}
lmkq := fn(x : ptr(u64)) -> Q {
  z : f64 = 1.0
  Q(f = F(p = Option(ptr(u64)).Some(x), tag = 8), t = 9)
}
lrd := fn() -> u64 {
  z : f64 = 2.0
  mut x : u64 = 30
  s := mk(ptr(x), 10)
  if s.a != 10 or s.c != 11 { return 1 }
  match s.o { Option::Some(p) => { if deref(p) != 30 { return 2 } }; Option::None => { return 3 } }
  n := mkn(4)
  match n.p { Option::Some(p) => { return 4 }; Option::None => {} }
  if n.tag != 4 { return 5 }
  q := mkq(ptr(x))
  match q.f.p { Option::Some(p) => { if deref(p) != 30 { return 6 } }; Option::None => { return 7 } }
  if q.f.tag != 5 or q.t != 6 { return 8 }
  0
}
rd := fn() -> u64 {
  mut y : u64 = 20
  s := lmk(ptr(y), 3)
  if s.a != 3 or s.c != 5 { return 1 }
  match s.o { Option::Some(p) => { if deref(p) != 20 { return 2 } }; Option::None => { return 3 } }
  q := lmkq(ptr(y))
  match q.f.p { Option::Some(p) => { if deref(p) != 20 { return 4 } }; Option::None => { return 5 } }
  if q.f.tag != 8 or q.t != 9 { return 6 }
  m := mk(ptr(y), 7)
  match m.o { Option::Some(p) => { if deref(p) + m.c != 28 { return 7 } }; Option::None => { return 8 } }
  n := mkn(1)
  match n.p { Option::Some(p) => { return 9 }; Option::None => {} }
  0
}
main := fn() -> u64 {
  r1 := lrd()
  if r1 != 0 { return r1 }
  r2 := rd()
  if r2 != 0 { return 10 + r2 }
  42
}
## expect: run 42
## The `ir_cross` row in scripts/e2e.sh keeps the legacy side legacy once the shared IR builds a float local.
