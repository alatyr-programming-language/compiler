## #2156 / Functions §2.3 — an immutable binding passed to an `in out` parameter through an alias of the function
## is refused like the direct call. It was accepted, and the binding was written: 9.
io := fn(in out x : u64) { x = 9 }
z := io
main := fn() -> u64 {
  x : u64 = 4
  z(x)
  x
}
## expect: reject "immutable binding at line 7"
