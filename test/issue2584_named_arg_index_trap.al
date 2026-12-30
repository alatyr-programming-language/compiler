## #2584 / Types §2.2, Functions §5.4: `k * 100` is past the end of `u8`, so it traps where it is written: before `stop`
## runs. The array has an element 300, so the position was taken for one that cannot fail, and `stop` ended the program
## with 7.
stop := fn() -> u64 { exit(7) ; 1 }
two := fn(a : u64, b : u8) -> u64 { a * 10 + u64(b) }
main := fn() -> u64 {
  t : [u8; 301] = [1; 301]
  k := u8(3)
  two(b = t[k * 100], a = stop())
}
## expect: trap
