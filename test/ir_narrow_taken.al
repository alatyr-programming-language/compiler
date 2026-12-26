## #1992: a local narrower than a word whose address is taken. It lives in a word of memory:
## a store through the pointer and a store by name are read back by either, at the value's own width.
set_b := fn(p : ptr(mut bool), v : bool) { deref(p) = v }
set_u := fn(p : ptr(mut u8), v : u8) { deref(p) = v }
set_i := fn(p : ptr(mut i16), v : i16) { deref(p) = v }
rd_i := fn(p : ptr(i16)) -> i16 { deref(p) }
flip := fn(in out b : bool) { b = not b }
bump := fn(in out n : u8) { n = n + 1 }
flag := fn(v : bool) -> u64 {
  mut ok := v
  set_b(ptr(mut ok), not v)
  first := ok
  flip(ok)
  if ok == first { return 100 }
  if ok { return 1 }
  2
}
byte := fn(v : u8) -> u64 {
  mut n := v
  set_u(ptr(mut n), 250)
  bump(n)
  if n != 251 { return 0 }
  n = 7
  q := ptr(n)
  u64(deref(q)) + u64(n)
}
half := fn(v : i16) -> i64 {
  mut n := v
  set_i(ptr(mut n), v - 300)
  if n != v - 300 { return 0 }
  n = n - 1
  i64(rd_i(ptr(n)))
}
main := fn() -> u64 {
  if flag(true) != 1 { return 1 }
  if flag(false) != 2 { return 2 }
  if byte(3) != 14 { return 3 }
  if half(5) != -296 { return 4 }
  if half(-7) != -308 { return 5 }
  42
}
## expect: run 42
