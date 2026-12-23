## Issue #1871 / Declarations §3.1 — the accepted side: an array read through a pointer, or held in
## another local, initializes and is assigned to a place of the SAME array type.
load := fn(p : ptr([u64; 2])) -> u64 {
  v : [u64; 2] = deref(p)
  v[0] + v[1]
}
main := fn() -> u64 {
  mut a : [u64; 2] = [30, 2]
  b : [u64; 2] = [4, 6]
  first := load(ptr(a))
  a = b
  first + a[0] + a[1]
}
## expect: run 42
