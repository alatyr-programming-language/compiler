## #778 / Concurrency §7.8 (OP-11): a float on EITHER side is enough: an integer literal beside it is a float by
## its context, so the operator has no integer to work on.
main := fn() -> u64 {
  y : f64 = 2.0
  if 7 % y > 0.5 { return 42 }
  7
}
## expect: reject "`%` with a FLOATING-POINT operand is ill-formed" "at line 5"
