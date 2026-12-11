## #2055 / Memory §4.5, MEM-17: the forms of pointer arithmetic that stay well-formed next to the three
## refused ones: an unsigned offset of any width, a literal offset, `p - n`, a chain `(p + n) + 1`, and
## a distance through the explicit integer reads. Bytes 10 20 30 42; each read below lands on 42 or 30.
## expect: run 42
main := fn() -> u64 {
  b : [u8; 4] = [10, 20, 30, 42]
  p : ptr(u8) = ptr(b[0])
  n : usize = 3
  k : u8 = 2
  e : ptr(u8) = ptr(b[3])
  a : ptr(u8) = unchecked (p + n)
  c : ptr(u8) = unchecked (p + k)
  d : ptr(u8) = unchecked (p + 1 + 2)
  f : ptr(u8) = unchecked (e - n)
  g : ptr(u8) = unchecked (p + 3)
  dist : usize = unchecked (bitcast(usize, e) - bitcast(usize, p))
  if deref(a) != 42 or deref(c) != 30 or deref(d) != 42 or deref(f) != 10 or deref(g) != 42 { return 1 }
  if dist != 3 { return 2 }
  42
}
