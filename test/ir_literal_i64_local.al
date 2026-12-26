## Epic #1992 — an unannotated array or tuple local whose elements are integer literals takes the native
## signed integer for each (Types §9.1), and the shared IR builds it. `arr` and `tup` go below zero, which an
## unsigned element would trap on; `wr` writes one component beside two it must not touch.
## `check_ir_took` pins the three.
##
## Parent 53a56806 (x86_64): the same answer from the legacy emitter; all three functions were refused.
## expect: run 42
arr := fn(i : usize) -> i64 {
  xs := [3, 5, 2 - 9]
  xs[0] - xs[1] + xs[i]
}
tup := fn() -> i64 {
  t := (4, 6)
  (t.0 - t.1) / 2
}
wr := fn() -> i64 {
  mut t := (10, 20, 30)
  t.1 = 0 - 7
  t.0 + t.1 + t.2
}
main := fn() -> u64 {
  if arr(2) != 0 - 9 { return 1 }
  if tup() != 0 - 1 { return 2 }
  if wr() != 33 { return 3 }
  42
}
