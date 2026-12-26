## expect: run 42
## A newline ends a bare `return`, `break` or `continue`, and a `break` that names its loop: no token
## that can begin a value continues a line (Grammar §2.6). So the line after it is another statement,
## as it is after a `;`, and neither runs.
mut N : u64 = 0
bump := fn() -> u64 { N += 1; N }
after_return := fn() {
  return
  bump()
}
after_semicolon := fn() { return; bump() }
main := fn() -> u64 {
  after_return()
  after_semicolon()
  loop {
    break
    bump()
  }
  mut i : u64 = 0
  while i < 3 {
    i += 1
    continue
    bump()
  }
  @label(o) loop {
    loop {
      break o
      bump()
    }
  }
  i = 3 # the value of `break` stands on its line
  v := loop {
    if i == 3 { break i + 36 }
    break 0
  }
  v + i + N
}
