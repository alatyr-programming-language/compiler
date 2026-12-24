## #2359 (Types §6.4; Stdlib appendix §3.5): a range slice of a view, and of an array with a bound known only
## at run time. The shared IR refused both as `expr Slice`. The slice is a view of the same elements, checked
## against the length of what it is cut from; both ends may equal it, and the slice may be empty.
sum := fn(v : Slice(u64)) -> u64 {
  mut t : u64 = 0
  mut i : usize = 0
  while i < v.len {
    t = t * 10 + v[i]
    i = i + 1
  }
  t
}
cut := fn(v : Slice(u64), lo : usize, hi : usize) -> u64 {
  w := v[lo..hi]
  if w.len == 0 { return 9 }
  sum(w)
}
rest := fn(v : Slice(u64), n : usize) -> u64 { sum(v[n..v.len]) }
arr := fn(lo : usize, hi : usize) -> u64 {
  a : [u64; 4] = [5, 6, 7, 8]
  w := a[lo..hi]
  sum(w)
}
twice := fn(v : Slice(u64), n : usize) -> u64 {
  x := v[n..v.len]
  y := x[n..x.len]
  sum(y)
}
main := fn() -> u64 {
  a : [u64; 4] = [1, 2, 3, 4]
  v := a[0..4]
  if cut(v, 1, 3) != 23 { return 1 }
  if cut(v, 0, 4) != 1234 { return 2 }
  if cut(v, 4, 4) != 9 { return 3 }
  if rest(v, 2) != 34 { return 4 }
  if arr(1, 4) != 678 { return 5 }
  if twice(v, 1) != 34 { return 6 }
  42
}
## expect: run 42
