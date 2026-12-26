## #1992 — a store through a view is checked against the view's length, not the array's (Types §6.4).
main := fn() -> u64 {
  mut a : [u64; 3] = [1, 2, 3]
  s := a[0..2]
  mut i : usize = 2
  s[i] = 7
  a[2]
}
## expect: trap
