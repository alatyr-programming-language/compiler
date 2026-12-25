## #1992, docs/ir.md §7.2 slice 8: `f32` and `f64` parameters and results in functions the shared IR builds.
## Every function here is IR-built on x86_64. Each check returns its own code; 42 when all hold.
Wide := struct { a : u64, b : u64, c : u64, d : u64, e : u64, f : u64, g : u64, h : u64, i : u64 }

## Integers and floats are counted apart: `x` is the first float, `n` the first integer.
mix := fn(n : u64, x : f64, m : i32, y : f32, z : f64) -> f64 { f64(n) * x + f64(m) * f64(y) - z }
## Past the sixth parameter a value is on the stack, whatever its type.
nine := fn(a : f64, b : u64, c : f32, d : f64, e : f32, f : u64, g : f32, h : u8, i : f64) -> f64 {
  a + f64(b) * 2.0 + f64(c) * 4.0 + d * 8.0 + f64(e) * 16.0 + f64(f) * 32.0 + f64(g) * 64.0 + f64(h) * 128.0 + i * 256.0
}
## The hidden result pointer moves the integer registers, not the float ones.
wide := fn(x : f64, n : u64, y : f32, m : u64, p : u64, q : u64, z : f32) -> Wide {
  Wide(a = bitcast(u64, x), b = n, c = u64(bitcast(u32, y)), d = m, e = p, f = q, g = u64(bitcast(u32, z)), h = 8, i = 9)
}
half := fn(x : f32) -> f32 { x / 2.0 }
same := fn(x : f64) -> f64 { x }
same32 := fn(x : f32) -> f32 { x }
power := fn(x : f64, n : u64) -> f64 {
  if n == 0 { return 1.0 }
  x * power(x, n - 1)
}
less := fn(x : f64, y : f64) -> bool { x < y }
ident := fn(T : type, x : T) -> T { x }
second := fn(T : type, U : type, x : T, y : U) -> U { y }

main := fn() -> u64 {
  if mix(3, 1.5, 0 - 2, 0.25, 0.5) != 3.5 { return 1 }
  if nine(1.0, 1, 1.0, 1.0, 1.0, 1, 1.0, 1, 1.0) != 511.0 { return 2 }
  if nine(0.0, 0, 0.0, 0.0, 0.0, 0, 0.5, 2, 0.25) != 352.0 { return 3 }
  w := wide(0.0 - 0.0, 7, 1.5, 11, 12, 13, 0.1)
  if w.a != 0 or w.b != 7 or w.c != 1069547520 or w.d != 11 { return 4 }
  if w.e != 12 or w.f != 13 or w.g != 1036831949 or w.h != 8 or w.i != 9 { return 5 }
  ## The nearest `f32` to 0.1, halved: exact, and not the nearest `f64` to 0.05.
  if bitcast(u32, half(0.1)) != 1028443341 { return 6 }
  if power(1.5, 3) != 3.375 { return 7 }
  inf := 1.0 / same(0.0)
  if same(inf) != inf or not less(same(0.0 - inf), inf) { return 8 }
  nan := inf - inf
  if same(nan) == same(nan) or less(nan, 1.0) or less(1.0, nan) { return 9 }
  if bitcast(u64, same(-0.0)) != 9223372036854775808 { return 10 }
  if bitcast(u32, same32(-0.0)) != 2147483648 { return 11 }
  ## The smallest subnormal `f32` survives the call.
  if bitcast(u32, same32(bitcast(f32, u32(1)))) != 1 { return 12 }
  if ident(f64, 2.5) != 2.5 { return 13 }
  if bitcast(u32, ident(f32, 0.1)) != 1036831949 { return 14 }
  if bitcast(u32, second(f64, f32, 3.0, 0.1)) != 1036831949 { return 15 }
  if second(f32, u64, 0.1, 77) != 77 { return 16 }
  42
}
## expect(x86_64): run 42
