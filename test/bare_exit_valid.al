## expect: run 42
## A bare `return` or `break` stays well-formed where no value is needed: a function without a result,
## a loop that is a statement inside one whose value is used, and code after a diverging statement, which
## is unreachable (Control Flow §3). `check_accept_bare_exit` holds the forms that not every backend builds
## yet.
mut N : u64 = 0
early := fn(v : u64) {
  if v == 0 { return; }
  N += v
}
stop := fn(v : u64) -> u64 {
  if v > 100 {
    panic("too large")
    return
  }
  return v
  return
}
never := fn(v : u64) -> u64 {
  loop { if v > 0 { return v } }
  return
}
main := fn() -> u64 {
  early(0)
  early(1)
  x := loop {
    loop { break }
    while true { break }
    if N == 1 { break N }
    panic("unreachable")
    break
  }
  x + N + stop(7) + never(33)
}
