## #1992 (Control Flow §9.3, Memory §5.8): a function with `defer` is built in the shared IR. The deferred
## actions of every scope the exit leaves run in reverse order at each exit: the fall-through, `return`,
## `break` and `continue`. The returned value is computed first, and an action reads its names as they are at
## the exit. The exits only the shared IR gets right are in scripts/e2e.sh, `ir_defer_held_test`.
mut LOG : u64 = 0
note := fn(n : u64) { LOG = LOG * 10 + n }
take := fn() -> u64 { v := LOG ; LOG = 0 ; v }

## The scope's end, in reverse order; a `defer` block is one action.
fall := fn() {
  defer note(1)
  defer { note(2) ; note(3) }
  note(4)
}
## The value is read before the action changes it.
value := fn() -> u64 {
  mut x : u64 = 5
  defer { note(x) }
  x = 7
  defer { x = 9 }
  return x
}
## An action per iteration, on `continue`, on `break` and at the end of the body.
spin := fn(stop : u64) -> u64 {
  mut i : u64 = 0
  while i < 9 {
    i += 1
    defer note(i)
    if i == 2 { continue }
    if i == stop { break }
  }
  i
}
## Both scopes' actions on a `return` from the inner loop, the inner first.
nest := fn() -> u64 {
  defer note(1)
  for i in 0..3 {
    defer note(2)
    for j in 0..3 {
      defer note(3)
      if i == 1 { return u64(i) + u64(j) + 7 }
      if j == 1 { break }
    }
  }
  0
}
main := fn() -> u64 {
  fall()
  if take() != 4231 { return 1 }
  if value() != 7 { return 2 }
  if take() != 9 { return 3 }
  if spin(4) != 4 { return 6 }
  if take() != 1234 { return 7 }
  if nest() != 8 { return 8 }
  if take() != 332321 { return 9 }
  42
}
## expect: run 42
