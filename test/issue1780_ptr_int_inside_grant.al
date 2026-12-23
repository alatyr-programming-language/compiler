## e2e / issue #1780 — Memory §4.5: both directions of the pointer <-> integer `bitcast` stay well-formed
## inside a grant, as `unchecked expr` and as `unchecked { … }`; a pointer-free bitcast needs none.
main := fn() -> u64 {
  s := "ab"
  n := unchecked bitcast(usize, s.ptr)
  mut b : u64 = 0
  unchecked {
    q := bitcast(ptr(u8), n + 1)
    b = u64(deref(q))
  }
  w : u64 = 56
  i := bitcast(i64, w)
  b - bitcast(u64, i)
}
## expect: run 42
