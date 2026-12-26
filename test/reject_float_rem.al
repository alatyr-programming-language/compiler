## #778 / Concurrency §7.8 (OP-11): `f32` and `f64` have no `%`. The parent accepted this and answered 7 on
## all four backends, where a remainder of 1.5 would answer 42.
main := fn() -> u64 {
  x : f64 = 7.5
  y : f64 = 2.0
  z := x % y
  if z > 1.0 { return 42 }
  7
}
## expect: reject "`%` with a FLOATING-POINT operand is ill-formed" "at line 6"
