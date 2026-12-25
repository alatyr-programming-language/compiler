## #1992: the float values the legacy x86_64 path answers differently from Concurrency §7. It carries an
## `f32` as an `f64`, so no `f32` operation rounds at `f32`; and it computes `-x` as `0 - x`, which is
## +0.0 for `x` = +0.0. The shared IR operates at the operand's own format and negates by the sign bit.
main := fn() -> u64 {
  ## 2^24 + 1 is not an `f32`: the sum is a tie and rounds to the even 2^24, before anything reads it.
  big : f32 = 16777216.0
  one : f32 = 1.0
  if big + one != big { return 1 }
  if (big + one) - big != 0.0 { return 2 }
  ## The quotient is rounded at `f32`, so its product with 3 is exactly 1.
  third := one / 3.0
  wide : f64 = third
  if wide != 0.3333333432674408 { return 3 }
  if wide == 0.3333333333333333 { return 4 }
  ## An `f32` overflows at its own largest value.
  top : f32 = 3.4028235e38
  twice := top * 2.0
  if twice / 2.0 == top { return 5 }
  ## A literal just above the middle of 1 and its successor is rounded once: through `f64` it would be
  ## the middle itself, and then the even 1.
  up : f32 = 1.0000000596046447753906250000001
  if up == 1.0 { return 6 }
  ## `-x` flips the sign of a zero, which only a division shows.
  z := 0.0
  if 1.0 / -z > 0.0 { return 7 }
  s : f32 = 0.0
  if one / -s > 0.0 { return 8 }
  if -z != z { return 9 }
  ## `-(-x)` is `x`, and `0.0 - x` is the subtraction as written.
  if 1.0 / -(-z) < 0.0 { return 10 }
  if 1.0 / (0.0 - z) < 0.0 { return 11 }
  42
}
## expect(x86_64): run 42
