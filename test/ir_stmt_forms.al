## Epic #1992 — valid forms the shared IR refused:
## - an `if` statement one branch of which has a value and the other none (Control Flow §4): both are
##   statements, the value is discarded;
## - a call right after a range's `..` (`0..count(n)`), which is not a method call on what precedes it;
## - an unannotated binding of a `match` or `if` whose arms are all `bool`, and a `bool` module value
##   declared below the function that reads it;
## - a constant whose value is an expression over literals (Comptime §1.1), at the lowest `i64`.
## expect: run 42
mut T : usize = 0
note := fn(n : usize) { T = T + n }
bump := fn(n : usize) -> usize { T = T + 10 * n; T }
mix := fn(c : bool) { if c { note(1) } else { bump(1) } }
nest := fn(c : bool, d : bool) {
  if c { if d { note(2) } else { bump(2) } }
  T = T + 100
}
count := fn(n : usize) -> usize { n + 1 }
upto := fn(n : usize) -> usize {
  mut s : usize = 0
  for i in 0..count(n) { s = s + i }
  s
}
LO : i64 = 0 - 9223372036854775807 - 1
lowest := fn(v : i64) -> bool { v == LO }
Kind := enum { Ka, Kb, Kc }
early := fn(k : Kind) -> usize {
  p := match k { Ka | Kb => { true }; Kc => { false } }
  q := if p { LATE } else { true }
  if p and q { return 1 }
  if q { return 2 }
  3
}
set := fn(b : bool) { LATE = b }
mut LATE := false
main := fn() -> i32 {
  mix(true)
  mix(false)
  nest(true, true)
  nest(true, false)
  nest(false, true)
  if T != 333 { return 1 }
  if upto(4) != 10 { return 2 }
  if not lowest(-9223372036854775807 - 1) or lowest(0) { return 3 }
  if early(Kind.Ka) != 3 or early(Kind.Kc) != 2 { return 4 }
  set(true)
  if early(Kind.Kb) != 1 { return 5 }
  42
}
