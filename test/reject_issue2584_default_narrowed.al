## #2584 / Functions §5.1, §5.4: `u8(n)` may trap, before or after what the default of `a` does. The number a `mut`
## local was bound to does not tell that it still fits.
mut N : u64 = 0
tick := fn() -> u64 { N = N + 1 ; N }
two := fn(a : u64 = tick(), b : u8) -> u64 { a * 10 + u64(b) }
main := fn() -> u64 {
  mut n := 2
  n = n + 300
  two(b = u8(n))
}
## expect: reject "leaves parameter `a` to its default, which would run before a written argument" "at line 9"
