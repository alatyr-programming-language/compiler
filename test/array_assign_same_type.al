## Issue #1871 / Declarations §3.1 — the accepted side: an array local is assigned to a place of the SAME
## array type. `issue1809_deref_whole_array` holds the same for an array read through a pointer.
main := fn() -> u64 {
  mut a : [u64; 2] = [30, 2]
  b : [u64; 2] = [4, 6]
  first := a[0] + a[1]
  a = b
  first + a[0] + a[1]
}
## expect: run 42
