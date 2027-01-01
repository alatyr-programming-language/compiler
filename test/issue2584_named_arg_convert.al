## #2584 / Types §4.6, Functions §5.4: `Me(m)` and `char(yes)` run the conversions the program declares, which are functions
## with effects like any other, so they keep the written order beside a call. They were taken for the built-in
## conversions, and each call below answered 12. A conversion of another type leaves the built-in ones as they are.
mut N : u64 = 0
tick := fn() -> u64 { N = N + 1 ; N }
Me := brand(u64)
to_me := @convert fn(v : u64) -> Me { N = N + 1 ; Me(N) }
to_letter := @convert fn(v : bool) -> char { N = N + 1 ; char(u32(N)) }
of_me := fn(a : u64, b : Me) -> u64 { a * 10 + u64(b) }
of_letter := fn(a : u64, b : char) -> u64 { a * 10 + u64(u32(b)) }
num := fn(a : u64 = tick(), b : u64) -> u64 { a * 10 + b }

main := fn() -> u64 {
  m : u64 = 5
  if of_me(b = Me(m), a = tick()) != 21 { return 1 }
  N = 0
  if of_me(b = Me(5), a = tick()) != 21 { return 2 }
  N = 0
  yes := true
  if of_letter(b = char(yes), a = tick()) != 21 { return 3 }
  N = 0
  c : u8 = 5
  if num(b = u64(c)) != 15 { return 4 }
  42
}
## expect: run 42
