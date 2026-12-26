## #1813: a struct result wider than eight words crosses between IR-built and legacy-emitted functions
## on x86_64 through legacy's hidden result pointer (`fn_returns_sret`): the caller passes the address of
## the receiving object in %rdi and the arguments from %rsi on, the callee writes the words through it.
## `mk`, `mk5`, `bump`, `fwd` and `rd` are built from the shared IR; `lmk` and `lrd` hold a float local,
## which keeps them on the legacy emitter. Each direction is a call: IR to IR, IR to legacy, legacy to IR.
W := struct { a : u64, b : u64, c : u64, d : u64, e : u64, f : u64, g : u64, h : u64, i : u64 }
mk := fn(v : u64) -> W {
  W(a = v, b = v + 1, c = v + 2, d = v + 3, e = v + 4, f = v + 5, g = v + 6, h = v + 7, i = v + 8)
}
## five arguments: the most the hidden pointer leaves registers for
mk5 := fn(p : u64, q : u64, r : u64, s : u64, t : u64) -> W {
  W(a = p, b = q, c = r, d = s, e = t, f = p + q, g = q + r, h = r + s, i = s + t)
}
bump := fn(w : W, k : u64) -> W {
  W(a = w.a + k, b = w.b, c = w.c, d = w.d, e = w.e, f = w.f, g = w.g, h = w.h, i = w.i + k)
}
fwd := fn(v : u64) -> W { mk(v + 100) }
lmk := fn(v : u64, u : u64) -> W {
  z : f64 = 1.0
  W(a = v, b = u, c = 30, d = 40, e = 50, f = 60, g = 70, h = 80, i = v + u)
}
lrd := fn() -> u64 {
  z : f64 = 2.0
  w := mk(10)
  if w.a != 10 or w.e != 14 or w.i != 18 { return 1 }
  x := mk5(1, 2, 3, 4, 5)
  if x.a != 1 or x.b != 2 or x.c != 3 or x.d != 4 or x.e != 5 { return 2 }
  if x.f != 3 or x.g != 5 or x.h != 7 or x.i != 9 { return 3 }
  y := bump(w, 5)
  if y.a != 15 or y.b != 11 or y.h != 17 or y.i != 23 { return 4 }
  f := fwd(1)
  if f.a != 101 or f.i != 109 { return 5 }
  0
}
rd := fn() -> u64 {
  w := lmk(7, 9)
  if w.a != 7 or w.b != 9 or w.c != 30 or w.h != 80 or w.i != 16 { return 1 }
  x := mk5(6, 7, 8, 9, 10)
  if x.a != 6 or x.e != 10 or x.f != 13 or x.i != 19 { return 2 }
  y := bump(lmk(1, 2), 3)
  if y.a != 4 or y.b != 2 or y.d != 40 or y.i != 6 { return 3 }
  f := fwd(2)
  if f.a != 102 or f.e != 106 or f.i != 110 { return 4 }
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
