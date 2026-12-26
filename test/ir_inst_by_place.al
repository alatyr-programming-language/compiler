## #1994 (Functions §2.3, §4.1): an instance's `out` / `in out` parameter denotes the caller's place, as a
## plain function's does. The shared IR refused such an instance and every call of one.
##   * `advance_by`: a struct that names no type parameter, written through beside a `T`;
##   * `trade_in`: an `in out T` at a scalar and at a narrow scalar;
##   * `store_to`: an `out T`;
##   * `tally`: an `in` struct that names no type parameter.
Cur := struct { off : u64, cap : u64 }

advance_by := fn(in out self : Cur, T : type, n : u64, tag : T) -> T {
  self.off = self.off + n
  tag
}
trade_in := fn(T : type, in out a : T, b : T) -> T {
  old := a
  a = b
  old
}
store_to := fn(T : type, out r : T, v : T) { r = v }
tally := fn(T : type, c : Cur, v : T) -> u64 { c.off + c.cap }

places := fn() -> u64 {
  mut c := Cur(off = 1, cap = 5)
  t := advance_by(c, u32, 3, 2)
  if t != 2 { return 100 }
  c.off + tally(u8, c, 1)
}
scalars := fn() -> u64 {
  mut k : u64 = 4
  o := trade_in(u64, k, 9)
  mut b : u8 = 250
  ob := trade_in(u8, b, 3)
  mut r : u64 = 0
  store_to(u64, r, 6)
  if ob != 250 { return 100 }
  k + o + u64(b) + r
}
passed_on := fn(in out n : u64) -> u64 { trade_in(u64, n, 5) }
again := fn() -> u64 {
  mut k : u64 = 2
  passed_on(k) + k
}

## 13 + 22 + 7
main := fn() -> u64 { places() + scalars() + again() }
## expect: run 42
