## #1580: `unchecked (e)` changes which checks run, never the value of an in-range operation (CG-7), so the
## integer converted from it is the value of `e`: a local, an arithmetic result, an array element.
elem := fn(xs : [f64; 2], i : usize) -> u64 { u64(unchecked (xs[i])) }
main := fn() -> u64 {
  x : f64 = 7.0
  h : f64 = 3.5
  t : [f64; 2] = [1.0, 7.0]
  mut i : usize = 0
  i = i + 1
  if u64(unchecked (x)) != 7 { return 1 }
  if u64(unchecked (h + h)) != 7 { return 2 }
  if u64(unchecked (t[i])) != 7 { return 3 }
  if elem(t, i) != 7 { return 4 }
  y : f64 = unchecked (t[i])
  if u64(y) != 7 { return 5 }
  42
}
## expect(x86_64): run 42
