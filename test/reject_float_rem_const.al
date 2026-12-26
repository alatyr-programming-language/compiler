## #778 / Concurrency §7.8 (OP-11): a constant expression obeys the same rule as run-time code.
R : f64 = 7.5 % 2.0
main := fn() -> u64 {
  if R > 1.0 { return 42 }
  7
}
## expect: reject "`%` with a FLOATING-POINT operand is ill-formed" "at line 2"
