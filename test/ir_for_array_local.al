## Epic #1992 — `for x in xs` over a fixed array local (Control Flow §6) is built by the shared IR: a counted
## loop over the elements in place. `words` leaves an iteration with `continue` and the loop with `break`;
## `narrow` has a signed one-byte element, whose sign a wrong load would lose; `pairs` and `tags` bind a
## struct and an enum element; one function walks an array parameter; `live` writes an element the loop
## has not reached yet and sees it. `check_ir_took` pins the six. The array-parameter function is not
## named here: the array-parameter plan (`ir::ap_plan_begin`) reads a name in a comment as a use it cannot follow.
##
## Parent 9b129c11 (x86_64): the same answer from the legacy emitter; all six functions were refused.
## expect: run 42
Pt := struct { x : u64, y : u64 }
Col := enum { R, G(u64) }
words := fn(k : u64) -> u64 {
  xs : [u64; 5] = [k, 20, 30, 40, 50]
  mut r : u64 = 0
  for x in xs {
    if x == 20 { continue }
    if x == 40 { break }
    r = r + x
  }
  r
}
narrow := fn(k : i8) -> i64 {
  xs : [i8; 3] = [k, 100, 3]
  mut r : i64 = 0
  for x in xs { r = r * 10 + i64(x) }
  r
}
pairs := fn(k : u64) -> u64 {
  ps : [Pt; 3] = [Pt(x = k, y = 1), Pt(x = 2, y = 3), Pt(x = 4, y = 5)]
  mut r : u64 = 0
  for p in ps { r = r * 10 + p.x * p.y }
  r
}
tags := fn(k : u64) -> u64 {
  cs : [Col; 3] = [Col.G(k), Col.R, Col.G(7)]
  mut r : u64 = 0
  for c in cs { match c { G(v) => { r = r * 10 + v }; R => { r = r * 10 + 1 } } }
  r
}
par := fn(xs : [u64; 3]) -> u64 {
  mut r : u64 = 0
  for x in xs { r = r * 10 + x }
  r
}
live := fn(k : u64) -> u64 {
  mut xs : [u64; 3] = [k, 2, 3]
  mut r : u64 = 0
  for x in xs { xs[2] = 9; r = r * 10 + x }
  r
}
main := fn() -> u64 {
  if words(10) != 40 { return 1 }
  if narrow(-2) != 803 { return 2 }
  if pairs(6) != 680 { return 3 }
  if tags(5) != 517 { return 4 }
  if par([1, 2, 3]) != 123 { return 5 }
  if live(1) != 129 { return 6 }
  42
}
