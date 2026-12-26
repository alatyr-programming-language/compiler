## Issue #1149 / Control Flow §4 — a value `if` with a branch of several statements still needs its
## other branch.
## expect: reject "must have an `else`"
main := fn() -> u64 {
  n : u64 = 3
  y : u64 = if n == 3 {
    t := n + 1
    t
  }
  y
}
