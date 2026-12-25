## #1992: `f64` and `f32` locals, literals, `+ - * /`, `-x` and the comparisons are built by the shared
## IR, one IEEE operation at the operands' own format (Concurrency §7). Every check returns its own
## code; 42 when all hold. `ir_float_core.al` holds the same function shape for the wrong-value cases
## the legacy path answers differently: an `f32` it computes as an `f64`, and `-x` of a zero.
##
##   * `sums` — the nearest-even rounding of each `f64` operation, and a literal read to its nearest
##     value (0.1 + 0.2 is not 0.3);
##   * `nans` — a NaN is unordered: `== < > <= >=` are false on either side, `!=` is true (§7.5);
##   * `infs` — division by zero and overflow answer an infinity, and nothing traps (§7.4);
##   * `subs` — a subnormal result is kept, not flushed to zero (§7.2);
##   * `lits` — literals take the type of their context: an `if`, a `match`, a `loop`, an operand.
sums := fn() -> u64 {
  a := 0.1
  b : f64 = 0.2
  s := a + b
  if s == 0.3 { return 1 }
  if s != 0.30000000000000004 { return 2 }
  if a * 3.0 == 0.3 { return 3 }
  if 1.0 / 3.0 != 0.3333333333333333 { return 4 }
  big : f64 = 9007199254740992.0
  if big + 1.0 != big { return 5 }
  if big + 3.0 != 9007199254740996.0 { return 6 }
  if b - a != 0.1 { return 7 }
  mut acc : f64 = 0
  mut i : u64 = 0
  while i < 10 { acc = acc + 0.1; i = i + 1 }
  if acc != 0.9999999999999999 { return 8 }
  0
}
nans := fn() -> u64 {
  z : f64 = 0.0
  n := z / z
  one := 1.0
  if n == n or n == one or one == n { return 11 }
  if n < one or one < n or n < n { return 12 }
  if n > one or one > n or n > n { return 13 }
  if n <= one or one <= n or n <= n { return 14 }
  if n >= one or one >= n or n >= n { return 15 }
  if not (n != n) or not (n != one) or not (one != n) { return 16 }
  x : f32 = 0.0
  m := x / x
  if m == m or m < x or m > x or m <= x or x >= m { return 17 }
  if not (m != x) { return 18 }
  0
}
infs := fn() -> u64 {
  z := 0.0
  one : f64 = 1
  inf := one / z
  if not (inf > 1.7976931348623157e308) { return 21 }
  if not (0.0 - inf < -1.7976931348623157e308) { return 22 }
  if inf != 1.0e308 * 10.0 { return 23 }
  if inf - inf == 0.0 { return 24 }
  if -one / z != -inf { return 25 }
  big : f32 = 3.4028235e38
  if not (big * 2.0 > big) { return 26 }
  z32 : f32 = 0.0
  if big + big != big / z32 { return 27 }
  0
}
subs := fn() -> u64 {
  t : f64 = 2.2250738585072014e-308
  h := t / 2.0
  if h == 0.0 { return 31 }
  if h * 2.0 != t { return 32 }
  least := 5e-324
  if least / 2.0 != 0.0 or not (least > 0.0) { return 33 }
  s : f32 = 1.1754944e-38
  if s / 2.0 == 0.0 { return 34 }
  0
}
lits := fn(k : u64) -> u64 {
  a := if k == 3 { 1.5 } else { 2 }
  if a != 1.5 { return 51 }
  b : f32 = if k == 4 { 1.5 } else { -0.1 }
  if b != -0.1 { return 52 }
  c : f32 = match k { 1 => { 0.5 }; 3 => { 0.7 }; _ => { 9.0 } }
  if c != 0.7 { return 53 }
  mut d : f32 = 0.0
  d = 0.1 + 0.2
  if d != 0.3 { return 54 }
  e : f64 = loop { break 2.5 }
  if e != 2.5 { return 55 }
  w : f64 = c
  if w == 0.7 { return 56 }
  if w != 0.699999988079071 { return 57 }
  0
}
main := fn() -> u64 {
  mut r := sums()
  if r != 0 { return r }
  r = nans()
  if r != 0 { return r }
  r = infs()
  if r != 0 { return r }
  r = subs()
  if r != 0 { return r }
  r = lits(3)
  if r != 0 { return r }
  42
}
## expect: run 42
