## #2584 / Functions §5.2, §5.4: a named call in an array or tuple that is itself an argument, in a nested array,
## in a store through a pointer and in a `break`.
## `two(b = 1, a = 2)` stayed a struct literal there, so the first call answered 2 for 21 without a diagnostic.
mut N : u64 = 0
tick := fn() -> u64 { N = N + 1 ; N }
two := fn(a : u64, b : u64) -> u64 { a * 10 + b }
arr := fn(t : [u64; 2], z : u64) -> u64 { t[0] + t[1] + z }
pair := fn(t : (u64, u64), z : u64) -> u64 { t.0 + t.1 + z }

main := fn() -> u64 {
  if arr(t = [two(b = 1, a = 2), 0], z = 0) != 21 { return 1 }
  if arr(t = [two(b = 4, a = 7), 0], z = 0) != 74 { return 2 }
  if arr(t = [1 + two(b = 1, a = 2), 0], z = 0) != 22 { return 3 }
  if arr([two(b = 1, a = 2), 0], 0) != 21 { return 4 }
  if pair(z = 1, t = (two(b = 1, a = 2), 3)) != 25 { return 5 }
  q : [[u64; 2]; 2] = [[two(b = 1, a = 2), 1], [2, 3]]
  if q[0][0] != 21 { return 6 }
  ## `z` runs first, then the element's `b`, then its `a`
  if arr(z = tick(), t = [two(b = tick(), a = tick()), 0]) != 33 { return 7 }
  x := loop { break two(b = 1, a = 2) }
  if x != 21 { return 8 }
  mut v : u64 = 1
  at := ptr(mut v)
  deref(at) = two(b = 1, a = 2)
  if v != 21 { return 9 }
  42
}
## expect: run 42
