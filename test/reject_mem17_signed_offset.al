## #2055 / Memory §4.5, MEM-17: in `p + n` the offset `n` is an unsigned count of bytes, so an `i64`
## offset is ill-formed, `unchecked` or not; the refusal is located at the offset.
main := fn() -> u64 {
  b : [u8; 4] = [10, 20, 30, 42]
  p : ptr(u8) = ptr(b[0])
  i : i64 = 3
  q : ptr(u8) = unchecked (p + i)
  u64(deref(q))
}
## expect: reject "with a SIGNED offset" "at line 7"
