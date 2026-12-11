## #2055 / Memory §4.5, MEM-17: two pointers in one `-` are not pointer arithmetic; a distance is
## written through the explicit integer reads, `bitcast(usize, p) - bitcast(usize, q)`.
main := fn() -> u64 {
  b : [u8; 4] = [10, 20, 30, 42]
  p : ptr(u8) = ptr(b[3])
  q : ptr(u8) = ptr(b[0])
  d : usize = unchecked (p - q)
  u64(d) + 39
}
## expect: reject "two POINTERS in one arithmetic operator" "at line 7"
