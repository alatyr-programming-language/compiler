## expect: run 42
## A bare `return` or `break` stays well-formed where no value is needed: a function without a result or
## with a named `out`, a `fn` value without a result inside a function that has one, a loop that is a
## statement inside one whose value is used, code after a diverging statement, which is unreachable
## (Control Flow §3), and a branch a `comptime if` does not select (Comptime §9.2).
mut N : u64 = 0
early := fn(v : u64) {
  if v == 0 { return }
  N += v
}
split := fn(v : u64, out hi : u64, out lo : u64) {
  hi = v / 10
  lo = v % 10
  if hi == 0 { return; }
  hi += 1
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
chosen := fn() -> u64 {
  comptime if false { return } else { return 5 }
}
after_defer := fn(v : u64) -> u64 {
  defer early(v)
  return v
}
main := fn() -> u64 {
  mut a : u64 = 0
  mut b : u64 = 0
  split(23, a, b)
  early(0)
  early(1)
  put := fn(v : u64) { if v > 9 { return }; N += v }
  put(10)
  put(2)
  x := loop {
    loop { break }
    while true { break }
    for i in 0..4 { if i == 2 { break } }
    if N == 3 { break N; break }
    panic("unreachable")
    break
  }
  d := after_defer(3)
  a + b + x + d + N + stop(7) + never(12) + chosen()
}
