## Issue #1149 / Control Flow §3 — a block in a binding may leave the function before it gives its value:
## the statements ahead of the value run, and a `return` among them returns. The parent refused the file.
## expect: run 42
f := fn(n : u64) -> u64 {
  x : u64 = {
    if n == 1 { return 41 }
    k := n * 2
    k + 1
  }
  x
}
main := fn() -> u64 {
  if f(3) != 7 { return 1 }
  f(1) + 1
}
