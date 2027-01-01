## #2584 / Types §4.4, Functions §5.4: the loop's variable is below zero first, where `u32(i)` traps, so the conversion
## stays before the call written after it. It was taken for one that cannot fail, and `stop` ended the program with 7.
stop := fn() -> u64 { exit(7) ; 1 }
two := fn(a : u64, b : u64) -> u64 { a * 10 + b }
main := fn() -> u64 {
  mut s : u64 = 0
  for i in -3..2 { s = s + two(b = u64(u32(i)), a = stop()) }
  s
}
## expect: trap
