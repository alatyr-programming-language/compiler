## #778 / Concurrency §7.8 (OP-11): `x %= y` is `x = x % y` (OP-2), so a float operand is ill-formed there too.
main := fn() -> u64 {
  mut x : f64 = 7.5
  x %= 2.0
  if x > 1.0 { return 42 }
  7
}
## expect: reject "`%` with a FLOATING-POINT operand is ill-formed" "at line 4"
