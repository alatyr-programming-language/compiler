## A `Slice(str)` is a view whose element is itself a two-word view (Types §6.4, §7). The shared IR refused
## every function that takes, returns, indexes or walks one.
total := fn(v : Slice(str)) -> usize {
  mut n : usize = 0
  for s in v { n = n + s.len }
  n
}
pick := fn(v : Slice(str), i : usize) -> str { v[i] }
same := fn(v : Slice(str)) -> Slice(str) { v }
joined := fn(addr : usize) -> u64 {
  p := unchecked bitcast(ptr(str), addr)
  v := Slice(str)(ptr = p, len = 3)
  w := same(v)
  s := w[1]
  t : str = v[2]
  mut i : usize = 0
  mut r : u64 = 0
  while i < w.len {
    if w[i] == "four" { r = r + 10 }
    i += 1
  }
  if pick(w, 0) != "a" { return 100 }
  if t != "seven77" { return 101 }
  r + u64(total(w)) + u64(s.len) * 4 + u64(s[0]) - 102
}
main := fn() -> u64 {
  mut words : [usize; 6] = [0, 1, 0, 4, 0, 7]
  a := "a"
  b := "four"
  c := "seven77"
  words[0] = unchecked bitcast(usize, a.ptr)
  words[2] = unchecked bitcast(usize, b.ptr)
  words[4] = unchecked bitcast(usize, c.ptr)
  joined(unchecked bitcast(usize, ptr(mut words))) + 4
}
## 10 + 12 + 16 + 'f' - 102 + 4
## expect: run 42
