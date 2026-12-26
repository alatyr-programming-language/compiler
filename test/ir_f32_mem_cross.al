## #1992, docs/ir.md §3.7: an `f32` in memory never crosses between a function the shared IR builds and one the
## legacy emitter does, which stores it as an `f64`. `l_*` and `main` call the slice-variadic `count`, which the
## IR does not build yet, so they are legacy-emitted on x86_64 and reach the legacy emission of `sum`, `bump`
## and `mk`; `i_calls` is IR-built and reaches their IR-built copies; `i_falls` calls `l_scale`, which has no
## such copy, so it is legacy-emitted too. 42 when every check holds.
Mixed := struct { v : f32, n : u64 }
count := fn(xs : ...u64) -> u64 { u64(xs.len()) }

mk := fn(a : f32, n : u64) -> Mixed { Mixed(v = a, n = n) }
bump := fn(in out v : f32) { v = v + 1.0 }
sum := fn(xs : Slice(f32)) -> f32 {
  mut t : f32 = 0.0
  for x in xs { t = t + x }
  t
}
l_scale := fn(m : Mixed) -> Mixed { Mixed(v = m.v * f32(u32(count(1, 2))), n = m.n + 1) }

i_calls := fn(k : f32) -> u64 {
  m := mk(k, 3)
  if m.v != k or m.n != 3 { return 1 }
  a : [f32; 3] = [1.0, 2.0, k]
  if sum(a[0..3]) != 3.0 + k { return 2 }
  mut v : f32 = k
  bump(v)
  if v != k + 1.0 { return 3 }
  0
}
i_falls := fn() -> u64 {
  m := l_scale(mk(1.25, 4))
  if m.v != 2.5 or m.n != 5 { return 4 }
  0
}

main := fn() -> u64 {
  if count(1, 2, 3) != 3 { return 10 }
  r := i_calls(0.5)
  if r != 0 { return r }
  s := i_falls()
  if s != 0 { return s }
  m := mk(1.5, 6)
  if m.v != 1.5 or m.n != 6 { return 11 }
  mut v : f32 = 0.5
  bump(v)
  if v != 1.5 { return 12 }
  l := l_scale(m)
  if l.v != 3.0 or l.n != 7 { return 13 }
  42
}
## expect(x86_64): run 42
