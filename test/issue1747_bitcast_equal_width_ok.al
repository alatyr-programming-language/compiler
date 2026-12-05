## Issue #1747 — equal-width bitcasts still run: `i64` from `u64`, and an `f64` round trip.
main := fn() -> u64 {
  x : u64 = 42
  y := bitcast(i64, x)
  f := bitcast(f64, x)
  z := bitcast(u64, f)
  bitcast(u64, y) + z - 42
}
## expect: run 42
