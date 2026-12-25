## The valid bare exits that some backend compiles to a trap for now, beside those of `bare_exit_valid`:
## a function with named `out`s, a `fn` value without a result inside a function that has one, a branch a
## `comptime if` does not select (Comptime §9.2), an action of `defer`, a `for` inside a `loop` whose value
## is used, and a statement after its `break` with a value. `check` accepts them all.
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
chosen := fn() -> u64 {
  comptime if false { return } else { return 5 }
}
after_defer := fn(v : u64) -> u64 {
  defer early(v)
  return v
}
fn_value := fn() -> u64 {
  put := fn(v : u64) { if v > 9 { return }; N += v }
  return 1
}
main := fn() -> u64 {
  x := loop {
    for i in 0..4 { if i == 2 { break } }
    if N == 0 { break 3; break }
  }
  mut a : u64 = 0
  mut b : u64 = 0
  split(23, a, b)
  a + b + x + after_defer(3) + chosen() + fn_value()
}
## expect: accept
