## Issue #1747 / Types §4.4 — a `[u64]` view is two words; `bitcast(u64, v)` has no equal-width reading.
main := fn() -> u64 {
  xs : [u64; 2] = [40, 2]
  v : [u64] = xs[0..2]
  bitcast(u64, v)
}
## expect: reject "type mismatch at line 5"
