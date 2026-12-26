## #1992 — a view local copied (`t := s`) and re-pointed (`s = s[1..]`), built in the shared IR (Types §7): a
## copy is a pair of its own over the same elements. In `shadow` every legacy emitter stores the inner
## `s := t` over the outer `s`, and the read after the block answers 1.
walk := fn() -> u64 {
  mut a : [u64; 5] = [1, 2, 3, 4, 5]
  mut b : [u64; 2] = [10, 20]
  mut s := a[0..5]
  mut n : u64 = 0
  while s.len != 0 {
    n = n * 10 + s[0]
    s = s[1..s.len]
  }
  if n != 12345 { return 1 }
  s = b[0..2]
  if s.len != 2 or s[1] != 20 { return 2 }
  t := s
  s = a[1..3]
  if t[0] != 10 or t.len() != 2 { return 3 }
  if s[0] != 2 { return 4 }
  s[1] = 9
  if a[2] != 9 { return 5 }
  0
}
shadow := fn() -> u64 {
  mut a : [u64; 4] = [1, 2, 3, 4]
  t := a[0..2]
  s := a[1..4]
  if a[1] == 2 {
    s := t
    if s[0] != 1 { return 6 }
  }
  if s[0] != 2 { return 7 }
  0
}
main := fn() -> u64 {
  r1 := walk()
  if r1 != 0 { return r1 }
  r2 := shadow()
  if r2 != 0 { return r2 }
  42
}
## expect: run 42
