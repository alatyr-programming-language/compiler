- **`%` and `%=` with an `f32` or `f64` operand are refused, at the operator (#778).** Concurrency §7.8
  (OP-11) defines the remainder for integers only. Such an expression compiled and answered a value that
  is no remainder, on every backend; it is now a compile error in run-time code, in a constant
  expression and inside `unchecked`.
