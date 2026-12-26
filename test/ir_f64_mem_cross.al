## #1992, docs/ir.md §3.7: `f64` values in memory that cross between a function the shared IR builds and one
## the legacy emitter does. `l_*` and `main` call the slice-variadic `count`, which the IR does not build
## yet, so they are legacy-emitted on x86_64; `i_*` are IR-built. Once the builder takes such a call, both
## sides are IR-built and the answers stay. 42 when every check holds.
P := struct { x : f64, y : f64 }
Tri := struct { a : f64, n : u64, b : f64 }
count := fn(xs : ...u64) -> u64 { u64(xs.len()) }

i_mk := fn(a : f64, b : f64) -> P { P(x = a, y = b) }
i_dot := fn(a : P, b : P) -> f64 { a.x * b.x + a.y * b.y }
i_tri := fn(t : Tri) -> Tri { Tri(a = t.b, n = t.n + 1, b = t.a) }
i_sum := fn(xs : Slice(f64)) -> f64 {
  mut t : f64 = 0.0
  for x in xs { t = t + x }
  t
}
i_scale := fn(in out xs : [f64; 3], k : f64) { xs[0] = xs[0] * k; xs[2] = xs[2] * k }
i_half := fn(x : f64) -> Option(f64) {
  if x == 0.0 { return Option(f64).None }
  Option(f64).Some(x / 2.0)
}
i_bump := fn(in out v : f64) { v = v + 1.0 }

l_mk := fn(a : f64, b : f64) -> P {
  k := count(1, 2)
  P(x = a + f64(k), y = b)
}
l_dot := fn(a : P, b : P) -> f64 {
  if count(1) != 1 { return 0.0 }
  a.x * b.x + a.y * b.y
}
l_half := fn(x : f64) -> Option(f64) {
  if count(1) != 1 or x == 0.0 { return Option(f64).None }
  Option(f64).Some(x / 2.0)
}
l_bump := fn(in out v : f64) { v = v + f64(count(1, 2)) }
l_sum := fn(xs : Slice(f64)) -> f64 {
  mut t : f64 = f64(count(1)) - 1.0
  for x in xs { t = t + x }
  t
}

## IR-built, calling legacy functions.
i_calls := fn() -> u64 {
  p := l_mk(1.5, 0.25)
  if p.x != 3.5 or p.y != 0.25 { return 1 }
  if l_dot(p, P(x = 2.0, y = 4.0)) != 8.0 { return 2 }
  match l_half(3.0) {
    Option.Some(v) => { if v != 1.5 { return 3 } }
    Option.None => { return 4 }
  }
  mut v : f64 = 0.5
  l_bump(v)
  if v != 2.5 { return 5 }
  a : [f64; 3] = [1.0, 2.0, 4.0]
  if l_sum(a[0..3]) != 7.0 { return 6 }
  0
}

main := fn() -> u64 {
  if count(1, 2, 3) != 3 { return 10 }
  r := i_calls()
  if r != 0 { return r }
  p := i_mk(1.5, 0.25)
  if p.x != 1.5 or p.y != 0.25 { return 11 }
  if i_dot(p, P(x = 2.0, y = 4.0)) != 4.0 { return 12 }
  t := i_tri(Tri(a = 1.5, n = 6, b = 2.5))
  if t.a != 2.5 or t.n != 7 or t.b != 1.5 { return 13 }
  mut a : [f64; 3] = [1.0, 2.0, 4.0]
  i_scale(a, 0.5)
  if i_sum(a[0..3]) != 4.5 { return 14 }
  match i_half(3.0) {
    Option.Some(v) => { if v != 1.5 { return 15 } }
    Option.None => { return 16 }
  }
  mut v : f64 = 0.5
  i_bump(v)
  if v != 1.5 { return 17 }
  42
}
## expect(x86_64): run 42
