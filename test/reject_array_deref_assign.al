## Issue #1871 / Declarations §3.1 — a plain `=` stores to its place, so `[u64; 3]` read through a pointer parameter
## is not stored to a `[u64; 2]` local.
load := fn(p : ptr(mut [u64; 3])) -> u64 {
  mut v : [u64; 2] = [0, 0]
  v = deref(p)
  v[0] + v[1]
}
main := fn() -> u64 {
  mut a : [u64; 3] = [40, 2, 7]
  load(ptr(mut a))
}
## expect: reject "type mismatch" "at line 5"
