## expect: run 42
## #2193: a string literal that stands only in a `break` value or in the body of a value loop has its
## read-only data emitted. Each was an undefined reference at link.

size := fn(a : str, b : str) -> u64 { u64(a.len) * 10 + u64(b.len) }
main := fn() -> u64 {
  mut acc : u64 = 1
  x : u64 = loop { break size("abc", "de") }
  y : u64 = loop {
    acc += size("", "abcd")
    break acc
  }
  x + y + 5
}
