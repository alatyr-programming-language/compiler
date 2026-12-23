## Issue #1871 / Declarations §3.1 — a plain `=` stores to its place, so a `[u64; 3]` local is not stored to a
## `[u64; 2]` one.
main := fn() -> u64 {
  a : [u64; 3] = [40, 2, 7]
  mut v : [u64; 2] = [0, 0]
  v = a
  v[0] + v[1]
}
## expect: reject "type mismatch" "at line 6"
