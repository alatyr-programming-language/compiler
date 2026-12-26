## expect: run 42
## #2193: a string literal that stands only in a `break` value or in the body of a value loop has its
## read-only data emitted. The legacy x86_64 emitter left each undefined at link; the shared IR answers it
## already, and `check_loop_value_runs` (`literals_f64`) holds a program that failed by default.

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
