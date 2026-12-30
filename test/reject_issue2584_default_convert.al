## #2584 / Types §4.6, Functions §5.1: `Me(m)` runs the conversion the program declares, which changes what the default
## of `a` returns. The call was built, with the default first.
mut N : u64 = 0
tick := fn() -> u64 { N = N + 1 ; N }
Me := brand(u64)
to_me := @convert fn(v : u64) -> Me { N = N + 1 ; Me(N) }
of_me := fn(a : u64 = tick(), b : Me) -> u64 { a * 10 + u64(b) }
main := fn() -> u64 {
  m : u64 = 5
  of_me(b = Me(m))
}
## expect: reject "leaves parameter `a` to its default, which would run before a written argument" "at line 10"
