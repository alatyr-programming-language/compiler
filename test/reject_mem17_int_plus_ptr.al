## #2055 / Memory §4.5, MEM-17: pointer arithmetic is written pointer first, `p + n`; an integer on the
## left of the pointer, `n + p`, is ill-formed, `unchecked` or not.
main := fn() -> u64 {
  b : [u8; 4] = [10, 20, 30, 42]
  p : ptr(u8) = ptr(b[0])
  n : usize = 3
  q : ptr(u8) = unchecked (n + p)
  u64(deref(q))
}
## expect: reject "an INTEGER plus or minus a POINTER" "at line 7"
