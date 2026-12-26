## #1992 — `==` over structs and enums that hold floats compares each float as `==` does (Stdlib appendix
## §2.6, Concurrency §7.5): a NaN equals nothing, itself included, and `-0.0` equals `0.0`.
F := struct { x : f64, n : u64 }
G := struct { x : f32, y : f32 }
E := enum { A(f64), B(u64), C }
H := struct { f : F, k : u64 }
nan := fn(z : f64) -> f64 { z / z }
main := fn() -> u64 {
  z : f64 = 0.0
  q := nan(z)
  a := F(x = q, n = 1)
  b := F(x = q, n = 1)
  if a == b { return 1 }
  if not (a != b) { return 2 }
  c := F(x = 0.0, n = 1)
  d := F(x = -0.0, n = 1)
  if c != d { return 3 }
  if F(x = 1.5, n = 1) != F(x = 1.5, n = 1) { return 4 }
  if F(x = 1.5, n = 1) == F(x = 2.5, n = 1) { return 5 }
  g := G(x = 1.5, y = 2.5)
  h := G(x = 1.5, y = 3.5)
  if g == h { return 6 }
  if g != G(x = 1.5, y = 2.5) { return 7 }
  e1 := E.A(q)
  e2 := E.A(q)
  if e1 == e2 { return 8 }
  if E.A(1.5) != E.A(1.5) { return 9 }
  h1 := H(f = F(x = 0.0, n = 2), k = 3)
  h2 := H(f = F(x = -0.0, n = 2), k = 3)
  if h1 != h2 { return 10 }
  42
}
## expect: run 42
