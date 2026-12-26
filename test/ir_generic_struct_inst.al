## #1798: an instance of a program's generic struct (`Pair(u64)`, `Pair(i64)`) in plain, non-generic
## functions: a parameter, a literal, a field read and write, a whole copy, and a call crossing between
## IR-built and legacy code by value in both directions. Types §5/§6: a monomorphised struct lays out
## exactly as the concrete struct with each type parameter replaced by its argument; every field here is
## one 8-byte word, so the instance is `8 * fields` bytes, field `i` at byte `8 * i`. #1798's own
## program (`deref` through an instance's pointer field) is `test/issue1798_generic_field_deref.al`.
## A floating-point local, which the shared IR does not build, keeps `lg_sum` and `main` on the legacy
## emitter. Each check answers its own code when it fails; 42 when all held.
Pair := fn(T : type) -> type { struct { x : T, y : u64 } }
## IR
sum := fn(p : Pair(u64)) -> u64 { p.x + p.y }
neg := fn(p : Pair(i64)) -> i64 { p.x - i64(p.y) }
bump := fn(p : Pair(u64)) -> u64 {
  mut q := p
  q.x = q.x + 1
  q.x + p.x + q.y
}
call_lg := fn(a : u64) -> u64 {
  p := Pair(u64)(x = a, y = 2)
  lg_sum(p)
}
## legacy
lg_sum := fn(p : Pair(u64)) -> u64 {
  f : f64 = 1.5
  if f > 2.0 { return 99 }
  p.x * 10 + p.y
}
main := fn() -> u64 {
  f : f64 = 1.5
  if f > 2.0 { return 99 }
  p := Pair(u64)(x = 40, y = 2)
  if sum(p) != 42 { return 2 }
  n := Pair(i64)(x = -40, y = 2)
  if neg(n) != -42 { return 3 }
  if bump(p) != 83 { return 4 }
  if call_lg(4) != 42 { return 5 }
  42
}
## expect: run 42
## The `ir_cross` row in scripts/e2e.sh keeps the legacy side legacy once the shared IR builds a float local.
