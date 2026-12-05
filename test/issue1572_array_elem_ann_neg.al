## Issue #1572 / #1871 — the element type is part of `[T; N]` too: `[u32; 2]` is not `[u64; 2]`.
main := fn() -> u64 {
  xs : [u32; 2] = [40, 2]
  ys : [u64; 2] = xs
  ys[0] + ys[1]
}
## expect: reject "type mismatch at line 4"
