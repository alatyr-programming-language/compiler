## Issue #1244 — the range check of `bits8(x)` beside a function value: 300 does not fit in 8 bits, so the
## checked conversion traps (Types §4.2) as it does in a function without a function value. Were the
## operand cut to 44 instead, the program would end with 7.
any8 := fn(b : bits8) -> bool { true }
main := fn() -> u64 {
  mut n : u64 = 299
  n = n + 1
  f := any8
  if f(bits8(n)) { 7 } else { 8 }
}
## expect: trap
