## #1992, docs/ir.md §3.7: `f32` and `f64` cross between a function the shared IR builds and one the legacy
## emitter does, in both directions. `l_*` and `main` call the slice-variadic `count`, which the IR does
## not build yet, so they are legacy-emitted on x86_64; `i_*` are IR-built. Once the builder takes such a
## call, both sides are IR-built and the answers stay. 42 when every check holds.
count := fn(xs : ...u64) -> u64 { u64(xs.len()) }

i_mix := fn(n : u64, x : f64, y : f32, m : u64) -> f64 { f64(n) * x + f64(y) * f64(m) }
i_single := fn(x : f32, y : f32) -> f32 { x + y }
i_bits := fn(x : f32) -> u32 { bitcast(u32, x) }
i_stack := fn(a : u64, b : f32, c : u64, d : f64, e : u64, f : u64, g : f32, h : f64, i : u64) -> f64 {
  f64(b) + d * 2.0 + f64(g) * 4.0 + h * 8.0 + f64(a + c + e + f + i) * 16.0
}
i_ident := fn(T : type, x : T) -> T { x }

l_mix := fn(n : u64, x : f64, y : f32, m : u64) -> f64 {
  k := count(1, 2)
  f64(n) * x + f64(y) * f64(m) + f64(k)
}
l_single := fn(x : f32, y : f32) -> f32 {
  k := count(1)
  if k != 1 { return 0.0 }
  x + y
}
l_stack := fn(a : u64, b : f32, c : u64, d : f64, e : u64, f : u64, g : f32, h : f64, i : u64) -> f64 {
  k := count(1)
  f64(b) + d * 2.0 + f64(g) * 4.0 + h * 8.0 + f64(a + c + e + f + i + k) * 16.0
}

## IR-built, calling legacy functions.
i_calls := fn() -> u64 {
  if l_mix(3, 1.5, 0.25, 6) != 8.0 { return 1 }
  if bitcast(u32, l_single(0.1, 0.0)) != 1036831949 { return 2 }
  if l_stack(1, 0.5, 2, 0.25, 3, 4, 0.125, 2.0, 5) != 273.5 { return 3 }
  0
}

main := fn() -> u64 {
  if count(1, 2, 3) != 3 { return 9 }
  r := i_calls()
  if r != 0 { return r }
  if i_mix(3, 1.5, 0.25, 6) != 6.0 { return 4 }
  if i_bits(0.1) != 1036831949 { return 5 }
  s := i_single(0.375, 0.25)
  if s != 0.625 { return 5 }
  if i_stack(1, 0.5, 2, 0.25, 3, 4, 0.125, 2.0, 5) != 257.5 { return 6 }
  if i_ident(f64, 2.5) != 2.5 { return 7 }
  t : f32 = i_ident(f32, 0.375)
  if t != 0.375 { return 8 }
  42
}
## expect(x86_64): run 42
