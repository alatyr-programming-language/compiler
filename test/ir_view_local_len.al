## #1992: an annotated view local has its type recorded, so a function that declares one is built in the
## shared IR; and `x.len()` of a view or a fixed array is the length `x.len` reads (Types TYP-21, §6.4).
total := fn(s : Slice(u64)) -> u64 {
  v : Slice(u64) = s[0..4]
  mut t : u64 = 0
  for i in 0..v.len() { t += v[i] }
  t
}
main := fn() -> u64 {
  xs : [u64; 4] = [1, 2, 3, 4]
  if total(xs[0..4]) != 10 { return 1 }
  42
}
## expect: run 42
