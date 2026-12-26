## #778 / Concurrency §7.8 (OP-11): a float `%` is ill-formed inside `unchecked` as in checked code; the rule is
## about the operator, not about a guard.
main := fn() -> u64 {
  x : f32 = 7.5
  z := unchecked (x % 2.0)
  if z > 1.0 { return 42 }
  7
}
## expect: reject "`%` with a FLOATING-POINT operand is ill-formed" "at line 5"
