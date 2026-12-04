## Issue #1747 — equal-width bitcasts still run: `i64` from `u64`, `f64` round trip, `usize` from a pointer.
main := fn() -> u64 {
  x : u64 = 42
  y := bitcast(i64, x)
  f := bitcast(f64, x)
  z := bitcast(u64, f)
  p := ptr(x)
  q := unchecked bitcast(usize, p)
  if q == 0 { return 1 }
  bitcast(u64, y) + z - 42
}
## expect: run 42
