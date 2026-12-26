## Issue #2285 / Type System §3.2 (OP-6) — a float is not an operand of the prelude's `shr`: `shr(f, 1)` built and
## answered a shifted image.
main := fn() -> u64 {
  f : f64 = 2.0
  shr(f, 1)
}
## expect: reject "type mismatch" "at line 5"
