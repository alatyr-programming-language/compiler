## Issue #1871 / Declarations §3.1 — `[u64; 3]` read through a pointer does not initialize a `[u64; 2]` binding.
main := fn() -> u64 {
  mut a : [u64; 3] = [40, 2, 7]
  p : ptr([u64; 3]) = ptr(a)
  v : [u64; 2] = deref(p)
  v[0] + v[1]
}
## expect: reject "type mismatch" "at line 5"
