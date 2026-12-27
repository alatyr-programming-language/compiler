## e2e (#1214, #2470, #590, #1285) — module values whose initializers are exact integers: a quotient
## above the `i64` range, the least `i32`, a negative one and one under `unchecked`.
## Every check adds its own bit; `main` answers 42 when all of them are set.
mut half : u64 = 18446744073709551615 / 2
mut last : u64 = 18446744073709551615 % 10
mut over := 18446744073709551615 > 1
mut five := unchecked (5)
least : i32 = 0 - 2147483647 - 1
minus := 0 - 5

bit := fn(ok : bool, n : u64) -> u64 { if ok { n } else { 0 } }
low := fn() -> u64 {
  bit(half == 9223372036854775807, 1) + bit(last == 5, 2) + bit(over, 4) + bit(five == 5, 8)
}
high := fn() -> u64 {
  a : i32 = least
  n : i64 = minus
  bit(a + 1 == -2147483647, 1) + bit(n == -5, 2)
}
main := fn() -> u64 {
  if low() != 15 { return low() }
  if high() != 3 { return 16 + high() }
  42
}
## expect: run 42
